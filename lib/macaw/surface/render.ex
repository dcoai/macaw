defmodule Macaw.Surface.Render do
  @moduledoc false
  # Rendering a validated surface (spec/06 §3.6), defined over its chrome and its cells
  # (`Macaw.Surface.Cells`): the chrome's opening, then one `div` per cell in reading
  # order, with the layout's classes and the instance's id, each its component's render
  # of its kind and assigns, then the chrome's closing. A runtime rendering each cell on
  # its own from the same two answers renders this markup by construction.

  alias Macaw.Surface.{Cells, Fetch, Judged, Validated}

  @doc false
  @spec render(Validated.t(), map(), keyword()) :: Phoenix.HTML.safe()
  def render(%Validated{} = validated, fetched, env) when is_map(fetched) and is_list(env) do
    # Rendering has no fault to answer (spec/00 §4.3): leaving out `now:` is a wrong call.
    Keyword.fetch!(env, :now)
    {:ok, judged} = judged(validated, env, [:chrome, :cells])
    rendered(validated, fetched, judged)
  end

  @doc false
  # Fetches and renders on one judgment of the env (`render/2`, #412): judged once, the
  # fetch reads its readers' judgment and the render its chrome's and cells', so the env's
  # keys are checked, its state resolved and the viewer's preferences built once.
  @spec fetch_render(Validated.t(), keyword()) :: Phoenix.HTML.safe()
  def fetch_render(%Validated{} = validated, env) when is_list(env) do
    judged = Judged.judge(validated, legal(validated, env), [:readers, :chrome, :cells])
    rendered(validated, Fetch.judged(validated, judged), judged)
  end

  # The legal values the surface's controls offer (spec/05 §6.7), read with the fetch's
  # sources, now and viewer when the host gives no `legal:` (spec/07 §2.2), each state its
  # own read when reading them together fails, so one source that can't answer leaves the
  # others' controls offered. A state whose values can't be read has none, and its control
  # draws `loading`.
  defp legal(%Validated{offered: []}, env), do: env

  defp legal(validated, env) do
    if Keyword.keyword?(env) and not Keyword.has_key?(env, :legal) and
         Keyword.has_key?(env, :sources) and Keyword.has_key?(env, :now) do
      read = Keyword.take(env, [:sources, :now, :viewer, :timeout, :manager])

      legal =
        case Macaw.Surface.Legal.legal(validated, read, names: validated.offered) do
          {:ok, legal} ->
            legal

          {:error, _faults} ->
            for name <- validated.offered,
                {:ok, one} <- [Macaw.Surface.Legal.legal(validated, read, names: [name])],
                reduce: %{},
                do: (acc -> Map.merge(acc, one))
        end

      env ++ [legal: legal]
    else
      env
    end
  end

  defp judged(validated, env, wanted) do
    if Keyword.keyword?(env),
      do: {:ok, Judged.judge(validated, env, wanted)},
      else: {:error, [{[], {:type, :keyword}}]}
  end

  # A value it can't build a cell's context from, or a state it can't render at, is a
  # wrong call, refused by the matches below.
  defp rendered(validated, fetched, judged) do
    {:ok, %{open: {:safe, open}, close: {:safe, close}}} = Cells.judged_chrome(validated, judged)
    {:ok, cells} = Cells.judged_cells(validated, validated.order, fetched, judged)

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
