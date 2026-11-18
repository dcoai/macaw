defmodule Macaw.Test.TableReference do
  @moduledoc """
  The built-in table's render as it was before its rows became keyed parts (#434, #438),
  frozen as the oracle a property over generated deliveries holds the table's flattened
  render to: `render/2` answers `{:safe, iodata}`, one value for the whole table.
  """

  alias Macaw.Builtin.{Columns, Selection, Text}
  alias Macaw.Component.{Client, Context, Drawn, Mode}
  alias Macaw.Data.{Delivery, Table}

  @doc "The table's `:content` render before #438, `{:safe, iodata}`."
  def render(:content, %{drawn: drawn, deliveries: %{"rows" => %Delivery{}}} = assigns)
      when drawn in [:capped, :stale] do
    {:safe,
     [
       Drawn.render(drawn, assigns.context) |> Phoenix.HTML.Safe.to_iodata(),
       render(:content, %{assigns | drawn: :live}) |> Phoenix.HTML.Safe.to_iodata()
     ]}
  end

  # The delivery's packed table (packed once, at fetch: #381); rows that don't pack draw as
  # no data.
  def render(:content, %{drawn: :live, deliveries: %{"rows" => %Delivery{} = delivery}} = assigns) do
    case Delivery.table(delivery) do
      {:ok, table} -> render_table(table, delivery, assigns)
      {:error, _faults} -> Drawn.render(:no_data, assigns.context)
    end
  end

  def render(:content, %{drawn: :live, context: context}), do: Drawn.render(:no_data, context)
  def render(:content, %{drawn: drawn, context: context}), do: Drawn.render(drawn, context)

  defp render_table(table, delivery, assigns) do
    settings = assigns.settings
    context = assigns.context
    names = Table.names(table)
    # The bound columns, checked against the schema at validation; unbound, every column.
    columns = Context.field(context, "rows", "columns") || names
    sort = if settings["sort"] in names, do: settings["sort"]
    identity = if settings["identity"] in names, do: settings["identity"]
    size = Table.size(table)

    # What every row shares, built once per render (#382): the select event's instance and
    # name, encoded and escaped (`Client.events/2`), and the rows' id prefix, checked once
    # by `Context.id/2` (`"<instance>-r"`, then `-` and the base64url spelling, which is
    # letters, digits, `-` and `_` and so needs no check of its own). The columns are read
    # from the packed table, each cell's text escaped once (#381), and no row is built.
    # Where events work, a row's identity is encoded once (`Client.row_scalar/1`, #410) and
    # spliced as both its event's value and its identity; where they don't, the builder is
    # inert and nothing is encoded.
    shared = %{
      encode: Mode.allows?(context.mode, :events),
      cells: Enum.map(columns, &Columns.read(table, &1, fn v -> escape(Text.value(v)) end)),
      identity: identity && {identity, Columns.read(table, identity)},
      select: identity && Client.events(context, "select"),
      id: identity && Context.id(context, "r") <> "-",
      # The selection the context carries (spec/03 §1.7.7): the columns it names, read
      # once, and `nil` with none, so a render with nothing selected reads nothing more.
      selection: Selection.read(context, table)
    }

    body =
      case order(table, delivery, sort, settings["order"], context) do
        :delivered -> rows_from(0, size, shared)
        {present, missing} -> [rows_at(present, shared), rows_at(missing, shared)]
      end

    {:safe,
     [
       ~s(<table class="mw-table"><caption>),
       escape(settings["caption"]),
       "</caption><thead><tr>",
       Enum.map(columns, &header(&1, sort, settings["order"], context)),
       "</tr></thead><tbody>",
       body,
       "</tbody></table>"
     ]}
  end

  # The rows in delivered order, walked with a counter.
  defp rows_from(i, size, _shared) when i == size, do: []
  defp rows_from(i, size, shared), do: [row(i, shared) | rows_from(i + 1, size, shared)]

  defp rows_at(indexes, shared), do: Enum.map(indexes, &row(&1, shared))

  # A column's header reads its field's label, its unit's display symbol after it, from the
  # source's schema (`Macaw.Builtin.Text.heading/3`); the sort button's value stays the field.
  # Its event carries the sort a click gives: the sorted ascending column flips to `desc`,
  # any other click sorts ascending, so two plain `set`s do it (spec/05 §6.1).
  defp header(column, sort, order, context) do
    next = if column == sort and order != "desc", do: "desc", else: "asc"

    aria =
      cond do
        column != sort -> ""
        order == "desc" -> ~s( aria-sort="descending")
        true -> ~s( aria-sort="ascending")
      end

    value = %{"sort" => column, "order" => next}
    heading = escape(Text.heading(context, "rows", column))

    # With a link for the sort (socketless, given the host's links: spec/03 §3.3), the
    # header is a link to the sorted view, which works with no socket and no script.
    case Client.link(context, "sort", value: value) do
      nil ->
        [
          ~s(<th scope="col"#{aria}><button type="button"),
          event(context, "sort", value: value),
          ~s( value="),
          escape(column),
          ~s(">),
          heading,
          "</button></th>"
        ]

      href ->
        [~s(<th scope="col"#{aria}><a href="), escape(href), ~s(">), heading, "</a></th>"]
    end
  end

  defp row(i, %{identity: identity} = shared) do
    case identity && {elem(identity, 0), Columns.at(elem(identity, 1), i)} do
      {field, value} when value != nil and value != false ->
        spelled = Text.value(value)
        picked = scalar(picked(value, spelled), shared.encode)
        escaped = escape(spelled)

        select = [
          ~s(<button type="button"),
          Client.row_event(shared.select, value: picked, identity: %{field => picked}),
          ~s( value="),
          escaped,
          ~s(">Select ),
          escaped,
          "</button> "
        ]

        id = [shared.id | Base.url_encode64(spelled, padding: false)]
        mark = Selection.attributes(Selection.at(shared.selection, i))
        [~s(<tr id="), id, ?", mark, ?> | cells_at(shared.cells, i, select)]

      _ ->
        mark = Selection.attributes(Selection.at(shared.selection, i))
        ["<tr", mark, ?> | cells_at(shared.cells, i, [])]
    end
  end

  # A row's cells, the select button in the first shown one; walked once, with no index.
  # A column the table doesn't have is an empty cell in every row.
  defp cells_at([], _i, _select), do: ["</tr>"]

  defp cells_at([column | rest], i, select),
    do: ["<td>", select, Columns.at(column, i) || [], "</td>" | cells_at(rest, i)]

  defp cells_at([], _i), do: ["</tr>"]

  defp cells_at([column | rest], i),
    do: ["<td>", Columns.at(column, i) || [], "</td>" | cells_at(rest, i)]

  # The attributes that make a button emit an event, macaw_component's client protocol
  # (spec/03 §1.6): rendered in :live and :socketless, none in :neutral and :print.
  defp event(context, name, opts) do
    context
    |> Client.event(name, opts)
    |> Phoenix.HTML.attributes_escape()
    |> Phoenix.HTML.safe_to_string()
  end

  # A row's identity for its event: encoded once where events work, else the term, which
  # an inert builder never reads.
  defp scalar(picked, true), do: Client.row_scalar(picked)
  defp scalar(picked, false), do: picked

  # A row's identity as the term it is: Client.event/3 writes it for the wire and
  # State.event/3 reads it back, so the selection equals the row's identity (#292). An atom
  # is its spelling, as a :category reads it; a value no state type holds, its spelling.
  defp picked(value, _spelled)
       when is_binary(value) or is_number(value) or is_boolean(value) or
              is_struct(value, DateTime),
       do: value

  defp picked(_value, spelled), do: spelled

  # The rows' order: as delivered with no sort, or with a delivery already in the sort's
  # order, ordered by a source or the runtime by keys the table's agree with (spec/05
  # §6.1, #381), capped or not (#410); else sorted by the column, nil last, ties in
  # delivered order, descending keeping nil last too: `{present, missing}`, each a list of
  # row indexes, sorted in one pass over the column and never concatenated.
  defp order(_table, _delivery, nil, _order, _context), do: :delivered

  defp order(table, delivery, column, order, context) do
    direction = if order == "desc", do: :desc, else: :asc

    if ordered?(table, delivery, column, context) do
      :delivered
    else
      {_i, present, missing} =
        Table.fold_column(table, column, {0, [], []}, fn
          nil, {i, present, missing} -> {i + 1, present, [i | missing]}
          value, {i, present, missing} -> {i + 1, [{key(value), i} | present], missing}
        end)

      sorted = present |> :lists.reverse() |> Enum.sort_by(&elem(&1, 0), direction)
      {Enum.map(sorted, &elem(&1, 1)), :lists.reverse(missing)}
    end
  end

  # A delivery the source or the runtime put in the slot's order (`order/2`, the table's
  # sort): in the sort's order already when the order's keys are the table's, a time's
  # instant, a number's value or a text's string, or a category's spelling where its
  # schema declares no order of its values (macaw_data's `Macaw.Data.Source.Order`). A
  # capped one too (#410): a source that stopped short serves its rows in the order
  # (`:source`), or finishing orders the rows it cut (`:sample`), once, at fetch, so no
  # render of the fetch sorts them again.
  defp ordered?(table, %Delivery{served: %{ordered: ordered}}, column, context)
       when ordered in [:source, :runtime, :sample] do
    case Table.column_type(table, column) do
      type when type in [:time, :number, :text] -> true
      :category -> unordered_category?(context, column)
      _other -> false
    end
  end

  defp ordered?(_table, _delivery, _column, _context), do: false

  defp unordered_category?(context, column) do
    case Map.fetch(context.schemas, "rows") do
      {:ok, schema} -> Macaw.Data.Schema.values(schema, column) == nil
      :error -> false
    end
  end

  defp key(%DateTime{} = t), do: DateTime.to_unix(t, :microsecond)
  defp key(%NaiveDateTime{} = t), do: NaiveDateTime.to_gregorian_seconds(t)
  defp key(%Date{} = d), do: Date.to_gregorian_days(d)
  defp key(value), do: value

  # Text escaped as iodata to splice into the markup, never flattened per cell (#382).
  defp escape(text) when is_binary(text) do
    {:safe, escaped} = Phoenix.HTML.html_escape(text)
    escaped
  end
end
