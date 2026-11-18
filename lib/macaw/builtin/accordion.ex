defmodule Macaw.Builtin.Accordion do
  @moduledoc """
  The built-in accordion (spec/05 §5.8), `"macaw.accordion"`: a container of one or more
  panes, one open at a time, of kind `:container`, `:pure`: the WAI-ARIA accordion
  pattern.

    * **parameters:** `label` (text, `"Sections"`), its name; `open` (text, `""`,
      bindable), the pane open, `""` for none;
    * **declarations:** no slots; the event `"open"` with its default action setting
      `open` from the event's value (spec/05 §5.3); it observes `:activate`;
    * **panes:** one or more; it shows the one `open` names, else none;
    * **markup:** a named group; per pane a heading at the context's level holding a
      button, `aria-expanded` whether its pane shows and `aria-controls` its panel,
      emitting `open` with the pane when closed and `""` when open, or, given a link for
      it, an `<a href>` to that view; then its panel, a region named by the button,
      holding the pane's markup when shown and empty and `hidden` when not. Buttons, not
      `<details>`, since a closed pane isn't rendered and the server must know which
      opens; in `:print` and `:neutral` every panel shows;
    * **stylesheet:** `stylesheet/0`, served at `stylesheet_path/0`, its content address.
  """

  use Macaw.Component, name: "macaw.accordion", kinds: [:container]
  @behaviour Macaw.Container

  alias Macaw.Builtin.Panes
  alias Macaw.Component.{Context, Drawn}

  @impl Macaw.Component
  def parameters do
    %{
      "label" => %{type: :text, default: "Sections", doc: "the accordion's name"},
      "open" => Panes.open("the pane open; empty for none")
    }
  end

  @impl Macaw.Component
  def declarations(_settings), do: Panes.declarations()

  @impl Macaw.Container
  def panes, do: {1, :infinity}

  @impl Macaw.Container
  def shown(settings, names), do: Enum.filter(names, &(&1 == settings["open"]))

  @doc """
  The accordion's one static stylesheet: its headings, buttons and panels, every color a
  theme custom property with the default theme's value as its fallback. It loads and
  imports nothing.
  """
  @spec stylesheet() :: String.t()
  def stylesheet do
    """
    .mw-accordion{font-family:var(--mw-font-family,sans-serif);color:var(--mw-text,#333333);border-block-start:1px solid var(--mw-grid,#e0e0e0)}
    .mw-accordion-heading{margin:0;font-size:1rem;border-block-end:1px solid var(--mw-grid,#e0e0e0)}
    .mw-accordion-button{font:inherit;color:inherit;background-color:transparent;border:0;inline-size:100%;text-align:start;padding:0.5rem 0.75rem;min-block-size:24px;cursor:pointer;display:block;text-decoration:none}
    .mw-accordion-button[aria-expanded="true"]{font-weight:600}
    .mw-accordion-button:focus-visible{outline:2px solid var(--mw-info,#3b6fa8);outline-offset:2px}
    .mw-accordion-panel{padding:0.75rem;border-block-end:1px solid var(--mw-grid,#e0e0e0)}
    .mw-accordion-panel[hidden]{display:none}
    """
  end

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  @impl Macaw.Component
  def render(:container, %{drawn: :live, context: context, settings: settings}) do
    panes = Panes.panes(settings)
    quiet? = Panes.quiet?(context)

    {:safe,
     [
       ~s(<div class="mw-accordion" role="group" aria-label="),
       Panes.escape(settings["label"]),
       ~s(">),
       Enum.map(panes, &section(&1, quiet? or &1.open, context)),
       "</div>"
     ]}
  end

  def render(:container, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)

  defp section(pane, shown?, context) do
    tag = Context.heading(context, 0)
    head = Panes.id(context, "head", pane.name)
    panel = Panes.id(context, "panel", pane.name)
    next = if shown?, do: "", else: pane.name

    attrs =
      ~s( class="mw-accordion-button" id="#{head}" aria-expanded="#{shown?}" aria-controls="#{panel}")

    [
      ~s(<#{tag} class="mw-accordion-heading">),
      Panes.control(context, next, attrs, Panes.escape(pane.label)),
      ~s(</#{tag}><div role="region" class="mw-accordion-panel" id="#{panel}" aria-labelledby="#{head}"),
      if(shown?, do: ">", else: " hidden>"),
      if(shown?, do: Panes.html(pane), else: []),
      "</div>"
    ]
  end
end
