defmodule Macaw.Builtin.Choice do
  @moduledoc false
  # What the built-in controls share (spec/05 §6.7): their choices rendered as native
  # `<select>`s, each named by its `<label>`, in one of three forms by what the mode allows.
  #
  #   * **A GET form** (`:socketless`, given the core's `form`, the host's links): one
  #     `<form method="get">` to the page's address, the visit's other params as hidden
  #     inputs, each select named by the URL parameter of its state and each option's value
  #     the text persistence writes, and a submit button. With no JavaScript, submitting it
  #     loads the view chosen, which `restore/3` reads back (spec/03 §3.3).
  #   * **Live forms** (`:live`, and `:socketless` with no links, inert until the socket
  #     connects as any event wire is): one `<form phx-change="mw-event">` a choice, with
  #     a stable id, `<instance>-choice-<i>-form`, its select named `mw` and each
  #     option's value the event's JSON payload
  #     (`Client.event/3`'s), so a change sends the one LiveView event every control sends
  #     (spec/03 §1.6), read by `Macaw.State.event/3`. A choice of a control of several
  #     carries the others' current values, so each change writes them all.
  #   * **Text** (`:neutral`, `:print`): each choice's label and its current option's words.
  #
  # A control of several choices groups them in a `<fieldset>` whose `<legend>` is its
  # label; one of one choice labels its select with it. Handed no choices (a kit's
  # fixture, which names no state), it renders one empty choice under its label.

  alias Macaw.Component.{Client, Context}

  @doc false
  # The control's markup. `labels` maps a choice's key to its select's label (`nil`, the
  # key of a one-choice control, to `label`); `words` an option's value under a key to the
  # words it shows; `none` the words of the option for no value, `""` for none offered.
  @spec render(Context.t(), map(), String.t(), keyword()) :: Phoenix.HTML.safe()
  def render(context, settings, event, opts) do
    label = settings["label"]
    none = Keyword.get(opts, :none, "")
    words = Keyword.fetch!(opts, :words)
    labels = Keyword.fetch!(opts, :labels)
    choices = choices(settings)
    multiple? = length(choices) > 1

    named =
      for {choice, i} <- Enum.with_index(choices),
          do: {choice, i, choice_label(choice, label, labels, multiple?)}

    markup =
      cond do
        Client.event(context, event, value: nil) == [] ->
          text(named, label, multiple?, words, none)

        settings["form"] != nil ->
          get_form(context, settings["form"], named, label, multiple?, words, none)

        true ->
          live_forms(context, event, choices, named, label, multiple?, words, none)
      end

    {:safe, markup}
  end

  defp choices(%{"choices" => [_ | _] = choices}), do: choices

  defp choices(_settings),
    do: [%{"key" => nil, "state" => nil, "field" => nil, "current" => nil, "options" => []}]

  defp choice_label(%{"key" => nil}, label, _labels, false), do: label
  defp choice_label(%{"key" => key}, _label, labels, _multiple?), do: labels.(key)

  # -- no events: the choices as text ------------------------------------------------------

  defp text(named, label, multiple?, words, none) do
    items =
      for {choice, _i, choice_label} <- named do
        [
          ~s(<span class="mw-control-label">),
          escape(choice_label),
          "</span> ",
          ~s(<span class="mw-control-chosen">),
          escape(chosen(choice, words, none)),
          "</span>"
        ]
      end

    head =
      if multiple?,
        do: [~s(<span class="mw-control-legend">), escape(label), "</span> "],
        else: []

    [~s(<p class="mw-control">), head, Enum.intersperse(items, "; "), "</p>"]
  end

  defp chosen(%{"current" => nil}, _words, none), do: if(none == "", do: "–", else: none)
  defp chosen(%{"key" => key, "current" => value}, words, _none), do: words.(key, value)

  # -- no socket: one GET form over the URL ------------------------------------------------

  defp get_form(context, form, named, label, multiple?, words, none) do
    hidden =
      for {name, value} <- form["hidden"],
          do: [
            ~s(<input type="hidden" name="),
            escape(name),
            ~s(" value="),
            escape(value),
            ~s(">)
          ]

    selects =
      for {choice, i, choice_label} <- named do
        id = Context.id(context, "choice-#{i}")

        options =
          for option <- options(choice, none) do
            [
              ~s(<option value="),
              escape(option_text(option)),
              ~s("),
              selected(choice, option),
              ">",
              escape(option_words(choice, option, words, none)),
              "</option>"
            ]
          end

        [
          label(id, choice_label),
          ~s(<select class="mw-control-select" id="),
          id,
          ~s(" name="),
          escape(choice["field"] || ""),
          ~s(">),
          options,
          "</select>"
        ]
      end

    [
      ~s(<form class="mw-control" method="get" action="),
      escape(form["action"]),
      ~s(">),
      group(multiple?, label, [hidden, selects]),
      ~s(<button type="submit" class="mw-control-apply">Apply</button>),
      "</form>"
    ]
  end

  # -- connected: one live form a choice ---------------------------------------------------

  defp live_forms(context, event, choices, named, label, multiple?, words, none) do
    forms =
      for {choice, i, choice_label} <- named do
        id = Context.id(context, "choice-#{i}")

        options =
          for option <- options(choice, none) do
            payload = payload(context, event, choices, choice, option["value"])

            [
              ~s(<option value="),
              escape(payload),
              ~s("),
              selected(choice, option),
              ">",
              escape(option_words(choice, option, words, none)),
              "</option>"
            ]
          end

        # A stable id for each live form, so LiveView recovers its select after a
        # reconnect (form recovery needs one) and two choices never share one.
        [
          ~s(<form class="mw-control-choice" id="),
          Context.id(context, "choice-#{i}-form"),
          ~s(" phx-change="),
          Client.event_name(),
          ~s(">),
          label(id, choice_label),
          ~s(<select class="mw-control-select" id="),
          id,
          ~s(" name="mw">),
          options,
          "</select></form>"
        ]
      end

    [~s(<div class="mw-control">), group(multiple?, label, forms), "</div>"]
  end

  # The event a choice of `value` sends: the value itself for a one-choice control, else
  # each key's value, this one's chosen and the others' current, so a change writes all.
  defp payload(context, event, choices, choice, value) do
    value =
      case choice["key"] do
        nil ->
          value

        key ->
          Map.new(choices, fn c ->
            {c["key"], if(c["key"] == key, do: value, else: c["current"])}
          end)
      end

    {_name, json} =
      List.keyfind(Client.event(context, event, value: value), Client.event_attribute(), 0)

    json
  end

  # -- shared ------------------------------------------------------------------------------

  # A choice's options, the option for no value first when the control offers one.
  defp options(choice, ""), do: choice["options"] || []

  defp options(choice, _none),
    do: [%{"value" => nil, "text" => ""} | choice["options"] || []]

  defp option_text(%{"text" => text}), do: text

  defp option_words(_choice, %{"value" => nil}, _words, none), do: none
  defp option_words(choice, %{"value" => value}, words, _none), do: words.(choice["key"], value)

  defp selected(%{"current" => current}, %{"value" => current}), do: " selected"
  defp selected(_choice, _option), do: []

  defp label(id, text),
    do: [~s(<label class="mw-control-label" for="), id, ~s(">), escape(text), "</label>"]

  defp group(true, label, inner),
    do: [
      ~s(<fieldset class="mw-control-group"><legend>),
      escape(label),
      "</legend>",
      inner,
      "</fieldset>"
    ]

  defp group(false, _label, inner), do: inner

  @doc false
  # A value as an option's words: its spelling.
  @spec spelling(term()) :: String.t()
  def spelling(value) when is_binary(value), do: value
  def spelling(value), do: to_string(value)

  @doc false
  # The controls' one stylesheet's rules, every color a theme custom property with the
  # default theme's value as its fallback.
  @spec stylesheet() :: String.t()
  def stylesheet do
    """
    .mw-control,.mw-control-choice{display:flex;flex-wrap:wrap;align-items:center;gap:0.5rem;margin:0;font-family:var(--mw-font-family,sans-serif);color:var(--mw-text,#333333)}
    .mw-control-group{display:flex;flex-wrap:wrap;align-items:center;gap:0.5rem;margin:0;padding:0;border:0}
    .mw-control-group legend{font-weight:600;padding:0}
    .mw-control-label,.mw-control-legend{font-weight:600}
    .mw-control-chosen{font-weight:400}
    .mw-control-select,.mw-control-apply{font:inherit;color:inherit;background-color:var(--mw-background,#ffffff);border:1px solid var(--mw-grid,#e0e0e0);border-radius:0.25rem;padding:0.25rem 0.5rem;min-block-size:24px}
    .mw-control-apply{cursor:pointer}
    .mw-control-select:focus-visible,.mw-control-apply:focus-visible{outline:2px solid var(--mw-info,#3b6fa8);outline-offset:2px}
    """
  end

  @doc false
  @spec escape(String.t()) :: iodata()
  def escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
