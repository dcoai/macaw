defmodule Macaw.Builtin.Tabs do
  @moduledoc """
  The built-in tabs (spec/05 §5.6), `"macaw.tabs"`: a container of one or more panes,
  one shown at a time, of kind `:container`, `:pure`: the WAI-ARIA tabs pattern.

    * **parameters:** `label` (text, `"Views"`), the tab list's name; `open` (text, `""`,
      bindable), the pane shown, the first for `""` or a name of no pane;
    * **declarations:** no slots; the event `"open"` with its default action setting
      `open` from the event's value, so opening a tab is a view change with no wiring
      (spec/05 §5.3); it observes `:activate`;
    * **panes:** one or more; it shows the one `open` names, else the first;
    * **markup:** a named tab list of `role="tab"` buttons, each controlling its
      `role="tabpanel"`, the shown one `aria-selected` and the list's one tab stop
      (roving focus: the others `tabindex="-1"`); given a link for a tab (socketless,
      with the host's links), it is an `<a href>` to the view with it open; the shown
      panel holds its pane's markup, the others are empty and `hidden`; in `:print` and
      `:neutral` every panel shows;
    * **stylesheet:** `stylesheet/0`, served at `stylesheet_path/0`, its content address.
  """

  use Macaw.Component, name: "macaw.tabs", kinds: [:container]
  @behaviour Macaw.Container

  alias Macaw.Builtin.Panes
  alias Macaw.Component.Drawn

  @impl Macaw.Component
  def parameters do
    %{
      "label" => %{type: :text, default: "Views", doc: "the tab list's name"},
      "open" => Panes.open("the pane shown; the first when it names none")
    }
  end

  @impl Macaw.Component
  def declarations(_settings), do: Panes.declarations()

  @impl Macaw.Container
  def panes, do: {1, :infinity}

  @impl Macaw.Container
  def shown(settings, names) do
    if settings["open"] in names, do: [settings["open"]], else: Enum.take(names, 1)
  end

  @doc """
  The tabs' one static stylesheet: the list, its tabs, the selected tab's mark and the
  panels, every color a theme custom property with the default theme's value as its
  fallback. It loads and imports nothing.
  """
  @spec stylesheet() :: String.t()
  def stylesheet do
    """
    .mw-tabs{font-family:var(--mw-font-family,sans-serif);color:var(--mw-text,#333333)}
    .mw-tabs-list{display:flex;flex-wrap:wrap;gap:0.25rem;border-block-end:1px solid var(--mw-grid,#e0e0e0)}
    .mw-tabs-tab{font:inherit;color:inherit;background-color:transparent;border:0;border-block-end:2px solid transparent;padding:0.5rem 0.75rem;min-block-size:24px;cursor:pointer;text-decoration:none}
    .mw-tabs-tab[aria-selected="true"]{font-weight:600;border-block-end-color:var(--mw-info,#3b6fa8)}
    .mw-tabs-tab:focus-visible,.mw-tabs-panel:focus-visible{outline:2px solid var(--mw-info,#3b6fa8);outline-offset:2px}
    .mw-tabs-panel{padding-block:0.75rem}
    .mw-tabs-panel[hidden]{display:none}
    """
  end

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  @impl Macaw.Component
  def render(:container, %{drawn: :live, context: context, settings: settings}) do
    panes = Panes.panes(settings)
    quiet? = Panes.quiet?(context)
    # The selected tab: the shown pane, the first when none shows.
    selected = Enum.find(panes, hd(panes), & &1.open).name

    {:safe,
     [
       ~s(<div class="mw-tabs"><div role="tablist" class="mw-tabs-list" aria-label="),
       Panes.escape(settings["label"]),
       ~s(">),
       Enum.map(panes, &tab(&1, &1.name == selected, context)),
       "</div>",
       Enum.map(panes, &panel(&1, quiet? or &1.open, context)),
       "</div>"
     ]}
  end

  def render(:container, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)

  # A tab: selected, the list's one tab stop; else reached by the arrow keys (roving focus).
  defp tab(pane, selected?, context) do
    attrs = [
      ~s( role="tab" class="mw-tabs-tab" id="),
      Panes.id(context, "tab", pane.name),
      ~s(" aria-controls="),
      Panes.id(context, "panel", pane.name),
      ~s(" aria-selected="#{selected?}" tabindex="#{if selected?, do: 0, else: -1}")
    ]

    Panes.control(context, pane.name, IO.iodata_to_binary(attrs), Panes.escape(pane.label))
  end

  defp panel(pane, shown?, context) do
    [
      ~s(<div role="tabpanel" class="mw-tabs-panel" id="),
      Panes.id(context, "panel", pane.name),
      ~s(" aria-labelledby="),
      Panes.id(context, "tab", pane.name),
      ~s(" tabindex="0"),
      if(shown?, do: ">", else: " hidden>"),
      if(shown?, do: Panes.html(pane), else: []),
      "</div>"
    ]
  end
end
