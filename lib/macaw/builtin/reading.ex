defmodule Macaw.Builtin.Reading do
  @moduledoc """
  One number from a slot's rows, as the built-in stat and meter read it (spec/05 §6.3,
  §6.4): the statistic a `reduce` setting names, over the field bound to the `value` role,
  in the delivered rows.

  `latest` and `delta` need the rows in time order, so a component using them asks its
  source for them newest first by its `t` role (`order/1`), and `latest` needs only one
  (`budget/1`). A slot with no time field has no latest: that is `:needs_time`, drawn
  `invalid` rather than an arbitrary row called the newest. **Absence is never zero:** a
  slot whose values are all gaps answers `nil`, whatever the statistic (`count` excepted,
  which counts them as none).
  """

  alias Macaw.Component.Context
  alias Macaw.Data.{Delivery, Format, Ops, Schema, Table}

  @reduces ~w(latest delta sum mean min max median count)
  @ordered ~w(latest delta)

  @doc "The `reduce` parameter's legal values."
  @spec reduces() :: [String.t(), ...]
  def reduces, do: @reduces

  @doc "The order a `reduce` asks of the slot: newest first by its `t` role, or none."
  @spec order(String.t()) :: Macaw.Component.order()
  def order(reduce) when reduce in @ordered, do: [{{:role, "t"}, :desc}]
  def order(_reduce), do: []

  @doc "The rows a `reduce` needs: one for `latest`, else every row up to the ceiling."
  @spec budget(String.t()) :: pos_integer() | nil
  def budget("latest"), do: 1
  def budget(_reduce), do: nil

  @doc """
  The notice a capped or stale delivery draws above the number, or none for one that is
  the whole answer to what was asked. `latest` asks for one row, so it is always reduced;
  when those are the first rows in its order, nothing is missing. It keeps the notice when
  the source cut its rows before they were ordered (`:sample`, which may not be the newest)
  or says it stopped short (`capped`), and every other statistic keeps it, having read only
  part of the data.
  """
  @spec notice(Macaw.Component.Drawn.t(), Delivery.t(), Context.t(), String.t()) ::
          Phoenix.HTML.Safe.t() | nil
  def notice(:capped, %Delivery{served: %{capped: false, ordered: ordered}}, _context, "latest")
      when ordered in [:source, :runtime],
      do: nil

  def notice(drawn, _delivery, context, _reduce), do: Macaw.Component.Drawn.render(drawn, context)

  @doc """
  The number `reduce` answers over a live slot's rows: `{:ok, number}`, `{:ok, nil}` for
  no readings, `:needs_time` for `latest` or `delta` with no time field, and `:no_rows` for
  rows that don't pack.
  """
  @spec value(Delivery.t(), Context.t(), String.t()) ::
          {:ok, number() | nil} | :needs_time | :no_rows
  def value(%Delivery{} = delivery, %Context{} = context, reduce) do
    case Delivery.table(delivery) do
      {:ok, table} ->
        read(reduce, table, field(context), Context.field(context, "rows", "t"))

      {:error, _faults} ->
        :no_rows
    end
  end

  # Rows come newest first when the order was answered, whoever answered it. The field is
  # read from the delivery's packed table (#381): `latest` its first row's value alone,
  # `count` its present values counted from the column's validity, listing none (#411),
  # every other statistic its present values folded from the column, which come newest
  # last, as `delta` reads them, and are put back in row order for the rest.
  defp read(reduce, _table, _field, nil) when reduce in @ordered, do: :needs_time

  defp read("latest", table, field, _time),
    do: {:ok, table |> Table.slice(0, 1) |> Table.fold_column(field, nil, fn v, _ -> v end)}

  defp read("count", table, field, _time), do: {:ok, Table.count_valid(table, field) || 0}

  defp read(reduce, table, field, _time) do
    readings = Table.fold_column(table, field, [], &reading/2) || []

    if reduce == "delta",
      do: statistic(reduce, readings),
      else: statistic(reduce, :lists.reverse(readings))
  end

  defp reading(nil, readings), do: readings
  defp reading(value, readings), do: [value | readings]

  defp statistic(_reduce, []), do: {:ok, nil}

  defp statistic(reduce, readings) do
    case Ops.aggregate(readings, reduce) do
      {:ok, _number} = answer -> answer
      {:error, _faults} -> :no_rows
    end
  end

  @doc """
  The parameters that say how the reading is written, the stat's and the meter's alike:
  `digits`, its decimals (`precision:` of `Macaw.Data.Format.for_measure/2`), `""` for the
  measure's own; and `format`, a d3-format specifier that overrides the number, `""` for
  none.
  """
  @spec writing_parameters() :: %{String.t() => map()}
  def writing_parameters do
    %{
      "digits" => %{
        type: :category,
        values: ["", "0", "1", "2", "3", "4", "5", "6"],
        default: "",
        doc: "decimal places; empty for the measure's own"
      },
      "format" => %{
        type: :text,
        default: "",
        doc: "a d3-format specifier for the number, over digits; empty for none"
      }
    }
  end

  @doc """
  The faults of a design's `format`, at its name: none for `""`, else the faults
  `Macaw.Data.Format.parse/2` answers for it. A specifier that is no format is the design's
  fault, found when its surface is validated, never by a render.
  """
  @spec format_faults(map()) :: [{[String.t() | atom(), ...], term()}]
  def format_faults(%{"format" => specifier}) when specifier not in [nil, ""] do
    case Format.parse(specifier) do
      {:ok, _format} -> []
      {:error, faults} -> for {path, reason} <- faults, do: {["format" | path], reason}
    end
  end

  def format_faults(_settings), do: []

  @doc """
  How the reading of `field` of the `rows` slot is written (macaw_data spec/05 §6): its
  measure's default format, the unit and quantity from the slot's schema, under the
  viewer's unit system, at the design's `digits` and `format`. A `count` counts rows, so
  its measure is `:count` whatever the field's. The locale is English, macaw_data's
  default, until a component's context carries the viewer's (macaw_component#64).
  `{:ok, format}`, or the faults `Macaw.Data.Format.for_measure/2` answers.
  """
  @spec writer(Context.t(), String.t(), map()) ::
          {:ok, Format.Measure.t()} | {:error, [Format.fault(), ...]}
  def writer(%Context{} = context, field, settings) do
    Format.for_measure(measure(context, field, settings["reduce"]),
      precision: precision(settings["digits"]),
      format: specifier(settings["format"]),
      system: context.preferences.units
    )
  end

  @doc """
  What the stat and the meter prepare for their placement (macaw_component spec/02 §1.1,
  #411): `writer/3`'s answer for the `value` role's field, the format built once from
  what holds for the placement's life (the slot's schema and binding, the viewer's unit
  system, `digits`, `format` and `reduce`), so no render builds it.
  """
  @spec prepare(map(), Context.t()) ::
          {:ok, {:ok, Format.Measure.t()} | {:error, [Format.fault(), ...]}}
  def prepare(settings, %Context{} = context),
    do: {:ok, writer(context, field(context), settings)}

  @doc """
  The format a render writes its reading with: the one its placement prepared
  (`prepare/2`), or built as `prepare/2` builds it when the render was handed none.
  """
  @spec format(map()) :: {:ok, Format.Measure.t()} | {:error, [Format.fault(), ...]}
  def format(%{prepared: nil, context: context, settings: settings}),
    do: writer(context, field(context), settings)

  def format(%{prepared: {:ok, %Format.Measure{}} = prepared}), do: prepared
  def format(%{prepared: {:error, [_ | _]} = prepared}), do: prepared

  @doc "The field the `value` role of the `rows` slot reads: its binding, else `value`."
  @spec field(Context.t()) :: String.t()
  def field(%Context{} = context), do: Context.field(context, "rows", "value") || "value"

  @doc "A reading as `writer/3`'s format writes it, its unit's suffix included."
  @spec write(Format.Measure.t(), number()) :: String.t()
  def write(%Format.Measure{} = format, number), do: Format.measure(format, number)

  defp measure(_context, _field, "count"), do: %{unit: nil, quantity: :count}

  defp measure(%Context{schemas: schemas}, field, _reduce) do
    case Map.fetch(schemas, "rows") do
      {:ok, schema} ->
        %{unit: attribute(schema, field, :unit), quantity: attribute(schema, field, :quantity)}

      :error ->
        %{unit: nil, quantity: nil}
    end
  end

  defp attribute(schema, field, key) do
    case Schema.fetch(schema, field, key) do
      {:ok, value} -> value
      :error -> nil
    end
  end

  defp precision(digits) when digits in [nil, ""], do: nil
  defp precision(digits), do: String.to_integer(digits)

  defp specifier(""), do: nil
  defp specifier(specifier), do: specifier
end
