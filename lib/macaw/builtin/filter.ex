defmodule Macaw.Builtin.Filter do
  @moduledoc """
  The built-in filter (spec/05 §6.7), `"macaw.filter"`: a choice of one value of one
  field, of kind `:control`, `:pure` (#452).

    * **parameters:** `label` (text, `"Filter"`), its select's label; `none` (text,
      `"All"`), the words of the option for no value, which clears the filter, `""` for
      no such option;
    * **declarations:** the event `"filter"`, its value the value chosen; no slots and no
      default actions: its placement's action sets the state it filters by,
      `%{on: "filter", set: "range", value: {:event, :value}}`, a `values_from` state a
      derived source or a slot's request reads;
    * **choices** (`Macaw.Control`): its options are its state's current legal values,
      handed by the core, so it offers what the data holds;
    * **markup:** a labeled native `<select>`: a GET form over the URL with no socket and
      the host's links, a live form sending `mw-event` connected, and the choice as text in
      `:neutral` and `:print`;
    * **stylesheet:** `stylesheet/0`, served at `stylesheet_path/0`, its content address.
  """

  use Macaw.Component, name: "macaw.filter", kinds: [:control]
  @behaviour Macaw.Control

  alias Macaw.Builtin.Choice
  alias Macaw.Component.Drawn

  @impl Macaw.Component
  def parameters do
    %{
      "label" => %{type: :text, default: "Filter", doc: "the select's label"},
      "none" => %{
        type: :text,
        default: "All",
        doc: "the words of the option for no value; empty for no such option"
      }
    }
  end

  @impl Macaw.Component
  def declarations(_settings), do: {:ok, events: ["filter"], observes: [:activate]}

  @impl Macaw.Control
  def chooses, do: "filter"

  @doc "The filter's one static stylesheet, the controls' own (the shared controls sheet)."
  @spec stylesheet() :: String.t()
  def stylesheet, do: Choice.stylesheet()

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  @impl Macaw.Component
  def render(:control, %{drawn: :live, context: context, settings: settings}) do
    Choice.render(context, settings, "filter",
      none: settings["none"],
      labels: fn _key -> settings["label"] end,
      words: fn _key, value -> Choice.spelling(value) end
    )
  end

  def render(:control, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)
end
