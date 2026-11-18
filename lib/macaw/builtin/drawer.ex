defmodule Macaw.Builtin.Drawer do
  @moduledoc """
  The built-in drawer (spec/05 §5.7), `"macaw.drawer"`: one pane behind a toggle, of kind
  `:container`, `:pure`: a disclosure, or a non-modal dialog.

    * **parameters:** `label` (text, `"Details"`), the drawer's name and its toggle's
      text; `open` (text, `""`, bindable), the pane's name when open, `""` when closed;
      `as` (`"disclosure"` or `"dialog"`), its pattern;
    * **declarations:** no slots; the event `"open"` with its default action setting
      `open` from the event's value (spec/05 §5.3); it observes `:activate`;
    * **panes:** exactly one; it shows it when `open` names it;
    * **markup:** a toggle button, `aria-expanded` whether the pane shows and
      `aria-controls` its panel, emitting `open` with the pane when closed and `""` when
      open, or, given a link for it, an `<a href>` to that view; the panel a named region
      (a disclosure) or a `<dialog>` named by the toggle with a close button first in it,
      holding the pane's markup when shown and empty and `hidden` when not;
    * **stylesheet:** `stylesheet/0`, served at `stylesheet_path/0`, its content address.
  """

  use Macaw.Component, name: "macaw.drawer", kinds: [:container]
  @behaviour Macaw.Container

  alias Macaw.Builtin.Panes
  alias Macaw.Component.{Context, Drawn}

  @impl Macaw.Component
  def parameters do
    %{
      "label" => %{type: :text, default: "Details", doc: "the drawer's name, its toggle's text"},
      "open" => Panes.open("the pane's name when open; empty when closed"),
      "as" => %{
        type: :category,
        values: ["disclosure", "dialog"],
        default: "disclosure",
        doc: "its pattern"
      }
    }
  end

  @impl Macaw.Component
  def declarations(_settings), do: Panes.declarations()

  @impl Macaw.Container
  def panes, do: {1, 1}

  @impl Macaw.Container
  def shown(settings, names), do: Enum.filter(names, &(&1 == settings["open"]))

  @doc """
  The drawer's one static stylesheet: the toggle, the panel and the dialog's close button,
  every color a theme custom property with the default theme's value as its fallback. It
  loads and imports nothing.
  """
  @spec stylesheet() :: String.t()
  def stylesheet do
    """
    .mw-drawer{font-family:var(--mw-font-family,sans-serif);color:var(--mw-text,#333333)}
    .mw-drawer-toggle{font:inherit;color:inherit;background-color:var(--mw-surface,#eef2f6);border:1px solid var(--mw-grid,#e0e0e0);border-radius:0.25rem;padding:0.5rem 0.75rem;min-block-size:24px;cursor:pointer;text-decoration:none;display:inline-block}
    .mw-drawer-toggle[aria-expanded="true"]{font-weight:600}
    .mw-drawer-panel{margin-block-start:0.5rem;padding:0.75rem;border:1px solid var(--mw-grid,#e0e0e0);background-color:var(--mw-background,#ffffff);color:inherit}
    .mw-drawer-panel[hidden]{display:none}
    .mw-drawer-close{font:inherit;color:inherit;background-color:transparent;border:0;padding:0.25rem;cursor:pointer;float:inline-end;text-decoration:none}
    .mw-drawer-toggle:focus-visible,.mw-drawer-close:focus-visible{outline:2px solid var(--mw-info,#3b6fa8);outline-offset:2px}
    """
  end

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  @impl Macaw.Component
  def render(:container, %{drawn: :live, context: context, settings: settings}) do
    [pane | _] = Panes.panes(settings)
    shown? = Panes.quiet?(context) or pane.open
    toggle = Context.id(context, "toggle")
    panel = Panes.id(context, "panel", pane.name)
    next = if shown?, do: "", else: pane.name

    toggle_attrs =
      ~s( class="mw-drawer-toggle" id="#{toggle}" aria-expanded="#{shown?}" aria-controls="#{panel}")

    {:safe,
     [
       ~s(<div class="mw-drawer">),
       Panes.control(context, next, toggle_attrs, Panes.escape(settings["label"])),
       panel(settings["as"], pane, shown?, toggle, panel, context),
       "</div>"
     ]}
  end

  def render(:container, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)

  defp panel("dialog", pane, shown?, toggle, id, context) do
    close =
      if shown?,
        do:
          Panes.control(
            context,
            "",
            ~s( class="mw-drawer-close" aria-label="Close"),
            "×"
          ),
        else: []

    [
      ~s(<dialog class="mw-drawer-panel" id="#{id}" aria-labelledby="#{toggle}"),
      if(shown?, do: " open>", else: " hidden>"),
      close,
      if(shown?, do: Panes.html(pane), else: []),
      "</dialog>"
    ]
  end

  defp panel(_disclosure, pane, shown?, toggle, id, _context) do
    [
      ~s(<div class="mw-drawer-panel" role="region" id="#{id}" aria-labelledby="#{toggle}"),
      if(shown?, do: ">", else: " hidden>"),
      if(shown?, do: Panes.html(pane), else: []),
      "</div>"
    ]
  end
end
