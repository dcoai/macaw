defmodule Macaw.Builtin.Sort do
  @moduledoc """
  The built-in sort (spec/05 §6.7), `"macaw.sort"`: a choice of the field a table sorts by
  and its order, of kind `:control`, `:pure` (#452).

    * **parameters:** `label` (text, `"Sort"`), the choices' legend; `field` (text,
      `"Sort by"`) and `order` (text, `"Order"`), the labels of the field's and the
      order's selects;
    * **declarations:** the event `"sort"`, its value `%{"sort" => field, "order" =>
      order}` as the table's own sort event carries it; its placement's actions set the
      table cell's per-cell state, declared on the surface with its legal values:
      `%{on: "sort", set: "birds.sort", value: {:event, [:value, "sort"]}}` and the same
      of `"order"`. Either may be left out, and the control offers the one it sets;
    * **choices** (`Macaw.Control`): the field's options are its state's legal values, the
      order's its own (`"asc"` and `"desc"`, written `Ascending` and `Descending`);
    * **markup:** a `<fieldset>` of two labeled native `<select>`s under its legend, or
      one labeled select, as the filter's (`Macaw.Builtin.Filter`);
    * **stylesheet:** `stylesheet/0`, the controls' own, served at `stylesheet_path/0`.
  """

  use Macaw.Component, name: "macaw.sort", kinds: [:control]
  @behaviour Macaw.Control

  alias Macaw.Builtin.Choice
  alias Macaw.Component.Drawn

  @impl Macaw.Component
  def parameters do
    %{
      "label" => %{type: :text, default: "Sort", doc: "the choices' legend"},
      "field" => %{type: :text, default: "Sort by", doc: "the field's select's label"},
      "order" => %{type: :text, default: "Order", doc: "the order's select's label"}
    }
  end

  @impl Macaw.Component
  def declarations(_settings), do: {:ok, events: ["sort"], observes: [:activate]}

  @impl Macaw.Control
  def chooses, do: "sort"

  @doc "The sort's one static stylesheet, the controls' own (the shared controls sheet)."
  @spec stylesheet() :: String.t()
  def stylesheet, do: Choice.stylesheet()

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  @impl Macaw.Component
  def render(:control, %{drawn: :live, context: context, settings: settings}) do
    Choice.render(context, settings, "sort",
      labels: fn
        "order" -> settings["order"]
        "sort" -> settings["field"]
        key -> key
      end,
      words: &words/2
    )
  end

  def render(:control, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)

  defp words("order", "asc"), do: "Ascending"
  defp words("order", "desc"), do: "Descending"
  defp words(_key, value), do: Choice.spelling(value)
end
