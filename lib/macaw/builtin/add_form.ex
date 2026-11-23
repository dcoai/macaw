defmodule Macaw.Builtin.AddForm do
  @moduledoc """
  The built-in add form (spec/05 §6.8), `"macaw.add_form"`: a form that adds a row to the
  visitor's overlay of a source (spec/13 §3), its fields from the source's schema, of
  kind `:control`, `:pure` (#453).

    * **parameters:** `label` (text, `"Add a row"`), the form's legend; `submit` (text,
      `"Add"`), its button's words; `closed` (text, `"Rows can't be changed here."`), what
      it says where the viewer may not change the rows or the mode takes no input;
    * **declarations:** the event `"add"`, its value the row, each field to its value;
      its placement's action names the source, `%{on: "add", add: "birds"}`;
    * **fields** (handed by the core, `@settings["fields"]`): the source's schema's, its
      identity fields first and then the rest in name order, each `%{"name", "label",
      "type", "options", "required", "value", "errors"}`; a category with declared values
      is a native `<select>`, any other field a text input, so every value the visitor
      types reaches the server and is judged there;
    * **refusals at their fields:** each field's refusals in words under it, linked by
      `aria-describedby`, the input `aria-invalid`, and a summary of them first, a
      `role="alert"` list linking each to its field; the row's own refusals in the
      summary alone. The text the visitor entered is kept;
    * **markup:** live, a `<form phx-submit="mw-submit">` (`Macaw.State.submit/4` reads
      it) with the event's payload in a hidden `mw` and each field `mw-row[<field>]`;
      with no socket and the host's links, the same fields in a `<form method="post">`
      to the page's address (spec/13 §3.5); in `:neutral` and `:print`, and where the
      viewer may not change the rows, a paragraph of `closed`;
    * **stylesheet:** `stylesheet/0`, served at `stylesheet_path/0`, its content address.
  """

  use Macaw.Component, name: "macaw.add_form", kinds: [:control]

  alias Macaw.Builtin.Choice
  alias Macaw.Component.{Client, Context, Drawn}

  @impl Macaw.Component
  def parameters do
    %{
      "label" => %{type: :text, default: "Add a row", doc: "the form's legend"},
      "submit" => %{type: :text, default: "Add", doc: "the submit button's words"},
      "closed" => %{
        type: :text,
        default: "Rows can't be changed here.",
        doc: "what the form says where no row can be added"
      }
    }
  end

  @impl Macaw.Component
  def declarations(_settings), do: {:ok, events: ["add"], observes: [:activate]}

  @doc """
  The add form's one static stylesheet: its fields, their refusals and its summary, every
  color a theme custom property with the default theme's value as its fallback.
  """
  @spec stylesheet() :: String.t()
  def stylesheet do
    """
    .mw-add{margin:0;font-family:var(--mw-font-family,sans-serif);color:var(--mw-text,#333333)}
    .mw-add-group{display:flex;flex-wrap:wrap;align-items:flex-end;gap:0.75rem;margin:0;padding:0;border:0}
    .mw-add-group legend{font-weight:600;padding:0;margin-block-end:0.5rem}
    .mw-add-field{display:flex;flex-direction:column;gap:0.25rem}
    .mw-add-label{font-weight:600}
    .mw-add-input,.mw-add-submit{font:inherit;color:inherit;background-color:var(--mw-background,#ffffff);border:1px solid var(--mw-grid,#e0e0e0);border-radius:0.25rem;padding:0.25rem 0.5rem;min-block-size:24px}
    .mw-add-input[aria-invalid="true"]{border-color:var(--mw-bad,#b3261e);border-width:2px}
    .mw-add-submit{cursor:pointer}
    .mw-add-input:focus-visible,.mw-add-submit:focus-visible,.mw-add-summary a:focus-visible{outline:2px solid var(--mw-info,#3b6fa8);outline-offset:2px}
    .mw-add-error{margin:0;color:var(--mw-bad,#b3261e);font-weight:600}
    .mw-add-summary{margin-block-end:0.75rem;padding:0.5rem 0.75rem;border:2px solid var(--mw-bad,#b3261e);border-radius:0.25rem}
    .mw-add-summary p{margin:0;font-weight:600}
    .mw-add-summary ul{margin:0.25rem 0 0;padding-inline-start:1.25rem}
    .mw-add-summary a{color:inherit}
    .mw-add-note{margin:0}
    """
  end

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  @impl Macaw.Component
  def render(:control, %{drawn: :live, context: context, settings: settings}) do
    changes = settings["changes"] || %{"writable" => true, "form" => nil}

    markup =
      case Client.event(context, "add") do
        [] ->
          note(settings)

        _wire ->
          if changes["writable"], do: form(context, settings, changes), else: note(settings)
      end

    {:safe, markup}
  end

  def render(:control, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)

  defp note(settings),
    do: [~s(<p class="mw-add mw-add-note">), escape(settings["closed"]), "</p>"]

  defp form(context, settings, changes) do
    fields = settings["fields"] || []
    errors = settings["errors"] || []
    {_name, payload} = List.keyfind(Client.event(context, "add"), Client.event_attribute(), 0)

    opening =
      case changes["form"] do
        nil ->
          [~s(<form class="mw-add" phx-submit="), Macaw.State.submit_event(), ~s(">)]

        %{"action" => action, "hidden" => hidden} ->
          [
            ~s(<form class="mw-add" method="post" action="),
            escape(action),
            ~s(">),
            for({name, value} <- hidden, do: hidden(name, value))
          ]
      end

    [
      opening,
      hidden("mw", payload),
      ~s(<fieldset class="mw-add-group"><legend>),
      escape(settings["label"]),
      "</legend>",
      summary(context, fields, errors),
      Enum.map(fields, &field(context, &1)),
      ~s(<button type="submit" class="mw-add-submit">),
      escape(settings["submit"]),
      "</button></fieldset></form>"
    ]
  end

  # Every refusal at once, first, each linking to its field, so a visitor who can't see
  # the form whole learns of each and can reach it.
  defp summary(context, fields, errors) do
    items =
      for(message <- errors, do: ["<li>", escape(message), "</li>"]) ++
        for field <- fields,
            message <- field["errors"] do
          [~s(<li><a href="#), id(context, field), ~s(">), escape(message), "</a></li>"]
        end

    case items do
      [] ->
        []

      items ->
        count = length(items)
        words = if count == 1, do: "1 problem", else: "#{count} problems"

        [
          ~s(<div class="mw-add-summary" role="alert"><p>),
          words,
          " with this row</p><ul>",
          items,
          "</ul></div>"
        ]
    end
  end

  defp field(context, field) do
    id = id(context, field)
    errors = field["errors"]
    error_id = id <> "-error"

    invalid =
      if errors == [],
        do: [],
        else: [~s( aria-invalid="true" aria-describedby="), error_id, ?"]

    required = if field["required"], do: " required", else: []

    input =
      case field["options"] do
        nil ->
          [
            ~s(<input class="mw-add-input" type="text" id="),
            id,
            ~s(" name="mw-row[),
            escape(field["name"]),
            ~s(]" value="),
            escape(field["value"]),
            ?",
            required,
            invalid,
            ">"
          ]

        options ->
          [
            ~s(<select class="mw-add-input" id="),
            id,
            ~s(" name="mw-row[),
            escape(field["name"]),
            ~s(]"),
            required,
            invalid,
            ~s(><option value=""></option>),
            for option <- options do
              selected = if option == field["value"], do: " selected", else: []

              [
                ~s(<option value="),
                escape(option),
                ?",
                selected,
                ">",
                escape(option),
                "</option>"
              ]
            end,
            "</select>"
          ]
      end

    messages =
      case errors do
        [] ->
          []

        errors ->
          [
            ~s(<p class="mw-add-error" id="),
            error_id,
            ~s(">),
            Enum.intersperse(Enum.map(errors, &escape/1), "; "),
            "</p>"
          ]
      end

    [
      ~s(<div class="mw-add-field"><label class="mw-add-label" for="),
      id,
      ~s(">),
      escape(field["label"]),
      "</label>",
      input,
      messages,
      "</div>"
    ]
  end

  # A field's id: the cell's, then `f-` and its name in base64url, which needs no check.
  defp id(context, field),
    do: Context.id(context, "f") <> "-" <> Base.url_encode64(field["name"], padding: false)

  defp hidden(name, value),
    do: [~s(<input type="hidden" name="), escape(name), ~s(" value="), escape(value), ~s(">)]

  defp escape(text), do: Choice.escape(text)
end
