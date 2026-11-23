defmodule Macaw.Builtin.ThemeSwitch do
  @moduledoc """
  The built-in theme switch (spec/05 §6.7), `"macaw.theme_switch"`: a choice of the
  viewer's theme, of kind `:control`, `:pure` (#452).

    * **parameters:** `label` (text, `"Theme"`), its select's label; `none` (text,
      `"Default"`), the words of the option for no theme, the host's, `""` for no such
      option;
    * **declarations:** the event `"theme"`, its value the theme's name; its placement's
      action sets the `theme` preference, `%{on: "theme", set: "theme", value: {:event,
      :value}}`, which rendering applies by itself (spec/03 §1.7.3);
    * **choices** (`Macaw.Control`): its options are the registry's themes, by name;
    * **markup:** a labeled native `<select>`, as the filter's (`Macaw.Builtin.Filter`);
    * **stylesheet:** `stylesheet/0`, the controls' own, served at `stylesheet_path/0`.
  """

  use Macaw.Component, name: "macaw.theme_switch", kinds: [:control]
  @behaviour Macaw.Control

  alias Macaw.Builtin.Choice
  alias Macaw.Component.Drawn

  @impl Macaw.Component
  def parameters do
    %{
      "label" => %{type: :text, default: "Theme", doc: "the select's label"},
      "none" => %{
        type: :text,
        default: "Default",
        doc: "the words of the option for no theme, the host's; empty for no such option"
      }
    }
  end

  @impl Macaw.Component
  def declarations(_settings), do: {:ok, events: ["theme"], observes: [:activate]}

  @impl Macaw.Control
  def chooses, do: "theme"

  @doc "The theme switch's one static stylesheet, the controls' own (the shared controls sheet)."
  @spec stylesheet() :: String.t()
  def stylesheet, do: Choice.stylesheet()

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  @impl Macaw.Component
  def render(:control, %{drawn: :live, context: context, settings: settings}) do
    Choice.render(context, settings, "theme",
      none: settings["none"],
      labels: fn _key -> settings["label"] end,
      words: fn _key, name -> String.replace(name, "_", " ") end
    )
  end

  def render(:control, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)
end
