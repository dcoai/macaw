defmodule Macaw.Builtin.Split do
  @moduledoc """
  The built-in split (spec/05 §5.9), `"macaw.split"`: two panes side by side or stacked,
  with a separator between them and a disclosure collapsing the second, of kind
  `:container`, `:pure`.

    * **parameters:** `label` (text, `"Split view"`), its name; `orientation`
      (`"horizontal"` or `"vertical"`); `position` (number, `50`, bindable), the first
      pane's share in percent, drawn at the nearest step of 10 from 10 to 90; `open`
      (`"both"` or `"first"`, bindable), whether the second pane shows;
    * **declarations:** no slots; the event `"open"` with its default action setting
      `open` from the event's value (spec/05 §5.3); it observes `:activate`;
    * **panes:** exactly two; it shows both for `"both"` and the first for `"first"`;
    * **markup:** a named group placed by classes, never inline style; the first pane's
      region; a focusable separator valued at the drawn position, controlling the first
      pane; a toggle, `aria-expanded` whether the second pane shows and `aria-controls`
      it, emitting `open` with `"first"` or `"both"`, or, given a link for it, an
      `<a href>` to that view; then the second pane's region, empty and `hidden` when
      collapsed. Moving the separator is the client's;
    * **stylesheet:** `stylesheet/0`, served at `stylesheet_path/0`, its content address.
  """

  use Macaw.Component, name: "macaw.split", kinds: [:container]
  @behaviour Macaw.Container

  alias Macaw.Builtin.Panes
  alias Macaw.Component.{Context, Drawn}

  @steps Enum.to_list(10..90//10)

  @impl Macaw.Component
  def parameters do
    %{
      "label" => %{type: :text, default: "Split view", doc: "the split's name"},
      "orientation" => %{
        type: :category,
        values: ["horizontal", "vertical"],
        default: "horizontal",
        doc: "side by side, or stacked"
      },
      "position" => %{
        type: :number,
        default: 50,
        bindable: true,
        doc: "the first pane's share in percent, drawn in steps of 10 from 10 to 90"
      },
      "open" => %{
        type: :category,
        values: ["both", "first"],
        default: "both",
        bindable: true,
        doc: "whether the second pane shows"
      }
    }
  end

  @impl Macaw.Component
  def declarations(_settings), do: Panes.declarations()

  @impl Macaw.Container
  def panes, do: {2, 2}

  @impl Macaw.Container
  def shown(%{"open" => "first"}, names), do: Enum.take(names, 1)
  def shown(_settings, names), do: names

  @doc """
  The drawn position of a `position` setting: the nearest step of 10 from 10 to 90.

      iex> Macaw.Builtin.Split.step(34)
      30
      iex> Macaw.Builtin.Split.step(99)
      90
  """
  @spec step(number()) :: pos_integer()
  def step(position) when is_number(position),
    do: position |> Kernel./(10) |> round() |> Kernel.*(10) |> max(10) |> min(90)

  @doc """
  The split's one static stylesheet: its two orientations, a rule per step of the first
  pane's share, the separator and the toggle, every color a theme custom property with
  the default theme's value as its fallback. It loads and imports nothing.
  """
  @spec stylesheet() :: String.t()
  def stylesheet do
    steps =
      for n <- @steps do
        ".mw-split-#{n}{grid-template-columns:#{n}fr auto #{100 - n}fr}\n" <>
          ".mw-split-vertical.mw-split-#{n}{grid-template-columns:none;grid-template-rows:#{n}fr auto #{100 - n}fr}\n"
      end

    IO.iodata_to_binary([
      ".mw-split{display:grid;gap:0.25rem;font-family:var(--mw-font-family,sans-serif);color:var(--mw-text,#333333)}\n",
      ".mw-split-horizontal{grid-auto-flow:column}\n",
      ".mw-split-vertical{grid-auto-flow:row}\n",
      steps,
      ".mw-split-pane{min-inline-size:0;overflow:auto}\n",
      ".mw-split-pane[hidden]{display:none}\n",
      ".mw-split-bar{display:flex;flex-direction:column;align-items:center;gap:0.25rem}\n",
      ".mw-split-vertical .mw-split-bar{flex-direction:row}\n",
      ".mw-split-separator{background-color:var(--mw-grid,#e0e0e0);min-inline-size:4px;min-block-size:4px;flex:1;align-self:stretch}\n",
      ".mw-split-separator:focus-visible,.mw-split-toggle:focus-visible{outline:2px solid var(--mw-info,#3b6fa8);outline-offset:2px}\n",
      ".mw-split-toggle{font:inherit;font-size:0.75rem;color:inherit;background-color:var(--mw-background,#ffffff);border:1px solid var(--mw-grid,#e0e0e0);border-radius:0.25rem;padding:0.25rem;min-block-size:24px;min-inline-size:24px;cursor:pointer;text-decoration:none}\n"
    ])
  end

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  @impl Macaw.Component
  def render(:container, %{drawn: :live, context: context, settings: settings}) do
    {first, second} =
      case Panes.panes(settings) do
        [first, second | _] -> {first, second}
        # Handed none, the second pane is the first's twin, so the pattern is whole.
        [only] -> {only, %{only | name: "second"}}
      end

    quiet? = Panes.quiet?(context)
    second_shown? = quiet? or second.open
    step = step(settings["position"])
    orientation = settings["orientation"]
    first_id = Panes.id(context, "panel", first.name)
    second_id = Panes.id(context, "panel", second.name)
    # The separator lies across the split: vertical between panes side by side.
    across = if orientation == "horizontal", do: "vertical", else: "horizontal"
    next = if second_shown?, do: "first", else: "both"

    toggle_attrs =
      ~s( class="mw-split-toggle" id="#{Context.id(context, "toggle")}" aria-expanded="#{second_shown?}" aria-controls="#{second_id}")

    toggle_text = [
      if(second_shown?, do: "Hide ", else: "Show "),
      Panes.escape(second.label || "")
    ]

    {:safe,
     [
       ~s(<div class="mw-split mw-split-#{orientation} mw-split-#{step}" role="group" aria-label="),
       Panes.escape(settings["label"]),
       ~s(">),
       pane(first, true, first_id),
       ~s(<div class="mw-split-bar"><div role="separator" class="mw-split-separator" tabindex="0" aria-orientation="#{across}" aria-valuenow="#{step}" aria-valuemin="10" aria-valuemax="90" aria-controls="#{first_id}" aria-label="Resize ),
       Panes.escape(first.label || ""),
       ~s("></div>),
       Panes.control(context, next, toggle_attrs, toggle_text),
       "</div>",
       pane(second, second_shown?, second_id),
       "</div>"
     ]}
  end

  def render(:container, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)

  defp pane(pane, shown?, id) do
    [
      ~s(<div role="region" class="mw-split-pane" id="#{id}" aria-label="),
      Panes.escape(pane.label || ""),
      if(shown?, do: ~s(">), else: ~s(" hidden>)),
      if(shown?, do: Panes.html(pane), else: []),
      "</div>"
    ]
  end
end
