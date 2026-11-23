defmodule Macaw.Builtin.Reset do
  @moduledoc """
  The built-in reset control (spec/05 §6.9), `"macaw.reset"`: one button that takes the
  page back to where it started, of kind `:control`, `:pure` (#453, macaw#446 need 5).

    * **parameters:** `label` (text, `"Start over"`), the button's words;
    * **declarations:** the event `"press"`, its placement's action the reset, `%{on:
      "press", reset: :view}` or `%{on: "press", reset: :all}` (spec/03 §1.3);
    * **markup:** live, a `<button type="button">` with the event's wire; with no socket
      and the host's links, a reset that moves only URL-held state is a link to the page
      it gives (`Macaw.Component.Client.link/3`), and one that also clears a visitor's
      changes to a source's rows, a write held on the server, is a `<form
      method="post">` to the page's address carrying the event as `mw`, which
      `Macaw.State.submit/4` applies (spec/13 §3.6); in `:neutral` and `:print`, its words
      alone;
    * **stylesheet:** `stylesheet/0`, served at `stylesheet_path/0`, its content address.
  """

  use Macaw.Component, name: "macaw.reset", kinds: [:control]

  alias Macaw.Builtin.Choice
  alias Macaw.Component.{Client, Drawn}

  @impl Macaw.Component
  def parameters do
    %{"label" => %{type: :text, default: "Start over", doc: "the button's words"}}
  end

  @impl Macaw.Component
  def declarations(_settings), do: {:ok, events: ["press"], observes: [:activate]}

  @doc """
  The reset control's one static stylesheet, every color a theme custom property with the
  default theme's value as its fallback.
  """
  @spec stylesheet() :: String.t()
  def stylesheet do
    """
    .mw-reset{font:inherit;font-family:var(--mw-font-family,sans-serif);color:var(--mw-text,#333333);background-color:var(--mw-background,#ffffff);border:1px solid var(--mw-grid,#e0e0e0);border-radius:0.25rem;padding:0.25rem 0.75rem;min-block-size:24px;cursor:pointer;text-decoration:none;display:inline-block}
    .mw-reset:focus-visible{outline:2px solid var(--mw-info,#3b6fa8);outline-offset:2px}
    .mw-reset-form{display:inline;margin:0}
    """
  end

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  @impl Macaw.Component
  def render(:control, %{drawn: :live, context: context, settings: settings}) do
    label = escape(settings["label"])
    form = get_in(settings, ["changes", "form"])

    markup =
      case {Client.event(context, "press"), form, Client.link(context, "press")} do
        {[], _form, _link} ->
          [~s(<span class="mw-reset">), label, "</span>"]

        {_wire, nil, href} when is_binary(href) ->
          [~s(<a class="mw-reset" href="), escape(href), ~s(">), label, "</a>"]

        {wire, %{"action" => action, "hidden" => hidden}, _link} ->
          {_name, payload} = List.keyfind(wire, Client.event_attribute(), 0)

          [
            ~s(<form class="mw-reset-form" method="post" action="),
            escape(action),
            ~s(">),
            for({name, value} <- hidden, do: hidden(name, value)),
            hidden("mw", payload),
            ~s(<button type="submit" class="mw-reset">),
            label,
            "</button></form>"
          ]

        {wire, nil, nil} ->
          [
            ~s(<button type="button" class="mw-reset"),
            wire |> Phoenix.HTML.attributes_escape() |> Phoenix.HTML.safe_to_string(),
            ">",
            label,
            "</button>"
          ]
      end

    {:safe, markup}
  end

  def render(:control, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)

  defp hidden(name, value),
    do: [~s(<input type="hidden" name="), escape(name), ~s(" value="), escape(value), ~s(">)]

  defp escape(text), do: Choice.escape(text)
end
