defmodule Macaw.Surface.Render do
  @moduledoc false
  # Rendering a validated surface (spec/06 §3.6), defined over its chrome and its cells
  # (`Macaw.Surface.Cells`): the chrome's opening, then one `div` per cell in reading
  # order, with the layout's classes and the instance's id, each its component's render
  # of its kind and assigns, then the chrome's closing. A runtime rendering each cell on
  # its own from the same two answers renders this markup by construction.

  alias Macaw.Surface.{Cells, Validated}

  @doc false
  @spec render(Validated.t(), map(), keyword()) :: Phoenix.HTML.safe()
  def render(%Validated{} = validated, fetched, env) when is_map(fetched) and is_list(env) do
    # Rendering has no fault to answer (spec/00 §4.3): leaving out `now:` is a wrong call,
    # and so is a value it can't build a cell's context from, or a state it can't render
    # at, refused by the matches below.
    Keyword.fetch!(env, :now)
    {:ok, %{open: {:safe, open}, close: {:safe, close}}} = Cells.chrome(validated, env)
    {:ok, cells} = Cells.cells(validated, fetched, env)

    {:safe, open ++ [Enum.map(cells, &cell/1), close]}
  end

  # A cell's `div`, with its layout's classes and its instance's id, around its
  # component's render.
  defp cell(%{module: module, kind: kind, classes: classes, instance: instance, assigns: assigns}) do
    [
      ~s(<div class="#{classes}" id="#{instance}">),
      module.render(kind, assigns) |> Phoenix.HTML.Safe.to_iodata(),
      "</div>"
    ]
  end
end
