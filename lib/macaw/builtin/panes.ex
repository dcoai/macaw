defmodule Macaw.Builtin.Panes do
  @moduledoc false
  # What the built-in containers share (spec/05 §5.2, §5.3): the panes they are handed in
  # `@settings["panes"]`, one empty pane when handed none; the control that opens a pane,
  # a button emitting `open` or, given a link for it, an `<a href>` to the view with it
  # open; ids from the context; and escaping.

  alias Macaw.Component.{Client, Context}

  @doc false
  # The container's parameter `open`, a bindable text (spec/05 §5.3).
  @spec open(String.t()) :: map()
  def open(doc),
    do: %{type: :text, default: "", bindable: true, doc: doc}

  @doc false
  # The declarations every built-in container shares: the event `open` and the default
  # action setting `open` from its value (spec/05 §5.3).
  @spec declarations() :: {:ok, keyword()}
  def declarations do
    {:ok,
     events: ["open"],
     actions: [%{on: "open", set: "open", value: {:event, [:value, "open"]}}],
     observes: [:activate]}
  end

  @doc false
  # The panes handed in `@settings["panes"]`, each `%{name, label, open, html}`; handed
  # none, one empty pane named `pane`, labeled by the container's label and shown.
  @spec panes(map()) :: [map(), ...]
  def panes(%{"panes" => [_ | _] = panes}),
    do:
      for(p <- panes, do: %{name: p["name"], label: p["label"], open: p["open"], html: p["html"]})

  def panes(settings),
    do: [%{name: "pane", label: settings["label"], open: true, html: {:safe, ""}}]

  @doc false
  # A pane's markup as iodata, empty for a pane not shown.
  @spec html(map()) :: iodata()
  def html(%{html: nil}), do: []
  def html(%{html: html}), do: Phoenix.HTML.Safe.to_iodata(html)

  @doc false
  # The control that sets `open` to `value`: an `<a href>` where the context links the
  # event (socketless with the host's links), else a `<button type="button">` with the
  # event wire (none in `:neutral` and `:print`). `attrs` are its other attributes, a
  # string beginning with a space; `inner` its content, iodata.
  @spec control(Context.t(), String.t(), String.t(), iodata()) :: iodata()
  def control(context, value, attrs, inner) do
    event = %{"open" => value}

    case Client.link(context, "open", value: event) do
      nil ->
        wire =
          context
          |> Client.event("open", value: event)
          |> Phoenix.HTML.attributes_escape()
          |> Phoenix.HTML.safe_to_string()

        [~s(<button type="button"), attrs, wire, ">", inner, "</button>"]

      href ->
        [~s(<a href="), escape(href), ~s("), attrs, ">", inner, "</a>"]
    end
  end

  @doc false
  # An id from the context, local to the instance: `<prefix>-<pane>`.
  @spec id(Context.t(), String.t(), String.t()) :: String.t()
  def id(context, prefix, pane), do: Context.id(context, prefix <> "-" <> pane)

  @doc false
  # Whether the mode lets a pane open: in `:print` and `:neutral` every pane shows.
  @spec quiet?(Context.t()) :: boolean()
  def quiet?(%Context{mode: mode}), do: mode in [:print, :neutral]

  @doc false
  @spec escape(String.t()) :: String.t()
  def escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
