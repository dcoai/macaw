defmodule Macaw.Builtin.Stat do
  @moduledoc """
  The built-in stat (spec/05 §6.3), `"macaw.stat"`: one number from a slot's rows, with its
  label and unit, of kind `:content`, `:pure`.

    * **parameters:** `label` (text, `""`, the field's label from the schema when empty);
      `reduce` (`Macaw.Builtin.Reading.reduces/0`, `"latest"`, bindable); `digits` (`""`, or
      `"0"` to `"6"` decimal places; `""` for the measure's own) and `format` (`""`, or a
      d3-format specifier over the number, a fault at its name when it's none), as
      `Macaw.Builtin.Reading.writing_parameters/0` gives them;
    * **declarations:** one slot, `rows`, with roles `value` (a `:number`) and `t` (the window
      field, optional, which `latest` and `delta` read by); reading load `:glance`;
    * **order and budget:** `latest` and `delta` ask for the rows newest first, `latest` for
      one row;
    * **markup:** the label as a heading, then the number in a `<data>`, written by its
      field's measure (`Macaw.Builtin.Reading.writer/3`), its unit included. A slot with no readings shows an en dash, never zero. `latest` or `delta` with
      no time field draws `invalid`. A capped or stale number draws its notice above it,
      but for a `latest` that is the whole answer (`Macaw.Builtin.Reading.notice/4`);
    * **stylesheet:** `stylesheet/0`, served at `stylesheet_path/0`, its content address.
  """

  use Macaw.Component, name: "macaw.stat", kinds: [:content]

  alias Macaw.Builtin.Reading
  alias Macaw.Component.{Context, Drawn}
  alias Macaw.Data.Delivery

  @impl true
  def parameters do
    %{
      "label" => %{type: :text, default: "", doc: "the heading; the field's label when empty"},
      "reduce" => %{
        type: :category,
        values: Reading.reduces(),
        default: "latest",
        bindable: true,
        doc: "the statistic of the value role's readings"
      }
    }
    |> Map.merge(Reading.writing_parameters())
  end

  @impl true
  def declarations(settings) do
    case Reading.format_faults(settings) do
      [] -> declared()
      faults -> {:error, faults}
    end
  end

  defp declared do
    {:ok,
     slots: %{
       "rows" => %{
         doc: "the rows to read",
         requires: %{
           "value" => %{type: :number, doc: "the field read"},
           "t" => %{
             type: :time,
             window: true,
             optional: true,
             doc: "when; latest and delta read by it"
           }
         }
       }
     },
     reading: :glance}
  end

  # The number's format, built once for the placement (#411).
  @impl true
  def prepare(settings, context), do: Reading.prepare(settings, context)

  @impl true
  def order("rows", %{"reduce" => reduce}), do: Reading.order(reduce)

  @impl true
  def budget("rows", %{"reduce" => reduce}, _size), do: Reading.budget(reduce)

  @doc """
  The stat's one static stylesheet, every color a theme custom property with the default
  theme's value as its fallback. It loads and imports nothing.
  """
  @spec stylesheet() :: String.t()
  def stylesheet do
    """
    .mw-stat{font-family:var(--mw-font-family,sans-serif);color:var(--mw-text,#333333)}
    .mw-stat-label{margin:0;font-size:0.875rem;font-weight:600}
    .mw-stat-value{margin:0;font-size:2rem;line-height:1.2}
    """
  end

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  # A capped or stale number is still a number: the notice, then the stat.
  @impl true
  def render(:content, %{drawn: drawn, deliveries: %{"rows" => %Delivery{} = delivery}} = assigns)
      when drawn in [:capped, :stale] do
    body = render(:content, %{assigns | drawn: :live})

    case Reading.notice(drawn, delivery, assigns.context, assigns.settings["reduce"]) do
      nil ->
        body

      notice ->
        {:safe, [Phoenix.HTML.Safe.to_iodata(notice), Phoenix.HTML.Safe.to_iodata(body)]}
    end
  end

  def render(:content, %{drawn: :live, deliveries: %{"rows" => %Delivery{} = delivery}} = assigns) do
    field = Reading.field(assigns.context)

    with {:ok, format} <- Reading.format(assigns),
         {:ok, number} <- Reading.value(delivery, assigns.context, assigns.settings["reduce"]) do
      render_stat(number, field, format, assigns)
    else
      {:error, _faults} -> Drawn.render(:invalid, assigns.context)
      :needs_time -> Drawn.render(:invalid, assigns.context)
      :no_rows -> Drawn.render(:no_data, assigns.context)
    end
  end

  def render(:content, %{drawn: :live, context: context}), do: Drawn.render(:no_data, context)
  def render(:content, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)

  defp render_stat(number, field, format, %{context: context, settings: settings}) do
    heading = Context.heading(context, 0)

    label =
      if settings["label"] == "",
        do: Context.label(context, "rows", field),
        else: settings["label"]

    {:safe,
     [
       ~s(<div class="mw-stat"><),
       heading,
       ~s( class="mw-stat-label">),
       escape(label),
       "</",
       heading,
       ~s(><p class="mw-stat-value">),
       shown(number, format),
       "</p></div>"
     ]}
  end

  defp shown(nil, _format), do: "–"

  defp shown(number, format) do
    [
      ~s(<data value="),
      to_string(number),
      ~s(">),
      escape(Reading.write(format, number)),
      "</data>"
    ]
  end

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
