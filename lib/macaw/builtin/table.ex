defmodule Macaw.Builtin.Table do
  @moduledoc """
  The built-in table (spec/05 §6.1), `"macaw.table"`: an HTML `<table>` of whole rows, of
  kind `:content`, `:pure`.

    * **parameters:** `caption` (text, `"Table"`); `identity` (text, `""`), the field naming
      each row, `""` for rows that can't be selected; `sort` (text, `""`, bindable), the
      field rows are sorted by; `order` (`"asc"` or `"desc"`, bindable); `first` (number,
      `0`, bindable), the first row a live table's range shows; `remove` (text, `""`), the
      words of each row's remove control, `""` for none;
    * **declarations:** one slot, `rows`, whose optional `columns` role names the fields
      shown, in order (any type, many), when unbound every column in the delivered table's
      order (`Macaw.Data.Table.names/1`: name order for rows given as maps);
      events `"sort"`, `"select"`, `"range"` and `"remove"`; default actions on `sort` setting `sort`
      and `order` from the event's value, so it sorts with no declarations, and on `range`
      setting `first`; it writes
      `selection` as an identity; it observes `:activate` and `:select`; reading load
      `:scan`;
    * **budget:** the rows its declared height shows at 32 px a row, times four, at least 10;
    * **range:** in `:live`, the rows its height shows and an overscan of half as many on
      each side, from its `first` row, the rest counted by an empty `<tbody
      class="mw-gap" data-mw-gap="N">` before and after them; its `range` event's default
      action sets `first`, which its request never reads, so moving it fetches nothing;
    * **markup:** a capped or stale table draws its notice above its rows; a caption, a header of scoped `<th>` each holding a real button that emits
      `sort` with the next sort as its value (`%{"sort" => field, "order" => next}`, `"desc"`
      on the column sorted ascending, else `"asc"`), the sorted column's `aria-sort`, a row
      per delivered row sorted when `sort`
      names a column (nil last, ties in delivered order), and with an `identity` field a
      `select` button in each row's first cell and the row's id from its identity; handed
      a selection in its context (spec/03 §1.7.7), the row holding it `mw-selected` with
      `aria-current`, every other `mw-muted`; with an `identity` and `remove` words, each
      row ends in a cell holding its remove control (spec/05 §6.8), a button emitting
      `remove` with the row's identity as its value, its accessible name the words and the
      identity ("Remove Hyacinth"), or with no socket and the host's links a POST form
      sending the same event; none where the core says the viewer may not change the rows;
    * **keyed rows:** a table's render is `Macaw.Builtin.Table.Rows`, its head, each row
      as `{key, version, markup}`, its tail and its scope, safe HTML that flattens to the
      markup above in every mode, each row keyed by its identity's spelling, else its
      position in the delivery, so a runtime placing rows by key sends only the rows that
      changed, and versioned by its chunk's version, its place there and its mark, so a
      runtime can keep a row's markup by scope and version; handed the rows its runtime
      holds (macaw_component's `held` assign), a row held by the render's scope and its
      version takes the held markup and isn't drawn, the bytes unchanged (#465);
    * **stylesheet:** `stylesheet/0`, served at `stylesheet_path/0`, its content address.
  """

  use Macaw.Component, name: "macaw.table", kinds: [:content]
  @behaviour Macaw.RequestReads

  alias Macaw.Builtin.{Columns, Selection, Text}
  alias Macaw.Builtin.Table.Rows
  alias Macaw.Component.{Client, Context, Drawn, Mode}
  alias Macaw.Data.{Delivery, Table}
  alias Macaw.Data.Table.Chunk

  @impl true
  def parameters do
    %{
      "caption" => %{type: :text, default: "Table", doc: "the table's name"},
      "identity" => %{type: :text, default: "", doc: "the field naming each row; empty for none"},
      "sort" => %{type: :text, default: "", bindable: true, doc: "the field rows are sorted by"},
      "order" => %{type: :category, values: ["asc", "desc"], default: "asc", bindable: true},
      "first" => %{
        type: :number,
        default: 0,
        bindable: true,
        doc: "the first row a live table's range shows, from 0, moved by its range event"
      },
      "remove" => %{
        type: :text,
        default: "",
        doc: "the words of each row's remove control; empty for none"
      }
    }
  end

  @impl true
  def declarations(_settings) do
    {
      :ok,
      # A click sets both from the next sort its button carries (spec/05 §6.1), so a table
      # sorts with no declarations (spec/03 §1.3).
      # A live table's scroll moves its range by its range event (#435), whose value names
      # the first row shown.
      slots: %{
        "rows" => %{
          doc: "the rows, whole",
          requires: %{
            "columns" => %{
              type: [:time, :number, :category, :text, :color, :point],
              many: true,
              optional: true,
              doc: "the fields shown, in order; every column when unbound"
            }
          }
        }
      },
      events: ["sort", "select", "range", "remove"],
      actions: [
        %{on: "sort", set: "sort", value: {:event, [:value, "sort"]}},
        %{on: "sort", set: "order", value: {:event, [:value, "order"]}},
        %{on: "range", set: "first", value: {:event, [:value, "first"]}}
      ],
      writes: %{"selection" => :identity},
      observes: [:activate, :select],
      reading: :scan
    }
  end

  @impl true
  def budget("rows", _settings, {_w, h}), do: max(10, trunc(h / 32) * 4)

  @doc """
  The table's one static stylesheet: the table, its caption, cells, header and select
  buttons, the sorted column's mark and the selected and muted rows, every color a theme
  custom property with the default theme's value as its fallback. It loads and imports
  nothing.
  """
  @spec stylesheet() :: String.t()
  def stylesheet do
    """
    .mw-table{border-collapse:collapse;inline-size:100%;font-family:var(--mw-font-family,sans-serif);color:var(--mw-text,#333333);background-color:var(--mw-background,#ffffff)}
    .mw-table caption{caption-side:top;text-align:start;font-weight:600;padding-block:0.25rem 0.5rem}
    .mw-table th,.mw-table td{text-align:start;padding:0.375rem 0.75rem;border-block-end:1px solid var(--mw-grid,#e0e0e0)}
    .mw-table th{border-block-end-color:var(--mw-axis,#666666)}
    .mw-table tbody tr:nth-child(even){background-color:var(--mw-surface,#eef2f6)}
    .mw-table button{font:inherit;color:inherit;background-color:transparent;border:0;padding:0;cursor:pointer}
    .mw-table th button,.mw-table th a{font-weight:600}
    .mw-table th a{color:inherit;text-decoration:none}
    .mw-table th[aria-sort] button::after,.mw-table th[aria-sort] a::after{margin-inline-start:0.25em}
    .mw-table th[aria-sort="ascending"] button::after,.mw-table th[aria-sort="ascending"] a::after{content:"\\25B2"}
    .mw-table th[aria-sort="descending"] button::after,.mw-table th[aria-sort="descending"] a::after{content:"\\25BC"}
    .mw-table td button{text-decoration:underline;color:var(--mw-info,#3b6fa8)}
    .mw-table button:focus-visible,.mw-table th a:focus-visible{outline:2px solid var(--mw-info,#3b6fa8);outline-offset:2px}
    .mw-table tr.mw-selected{outline:2px solid var(--mw-info,#3b6fa8);outline-offset:-2px;font-weight:600}
    .mw-table tr.mw-muted{opacity:0.5}
    .mw-table .mw-remove{inline-size:1%;white-space:nowrap}
    .mw-table .mw-remove form{display:inline;margin:0}
    .mw-table .mw-remove button{text-decoration:none;color:var(--mw-bad,#b3261e);border:1px solid currentColor;border-radius:0.25rem;padding:0 0.375rem}
    .mw-table .mw-hidden{position:absolute;inline-size:1px;block-size:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}
    """
  end

  @doc "The stylesheet's path, its content address (`Macaw.Component.Stylesheet.path/1`)."
  @spec stylesheet_path() :: String.t()
  def stylesheet_path, do: Macaw.Component.Stylesheet.path(stylesheet())

  # Capped and stale rows are still rows: the notice, then the table, the notice opening
  # its keyed parts' head.
  @impl true
  def render(:content, %{drawn: drawn, deliveries: %{"rows" => %Delivery{}}} = assigns)
      when drawn in [:capped, :stale] do
    notice = Drawn.render(drawn, assigns.context) |> Phoenix.HTML.Safe.to_iodata()

    case render(:content, %{assigns | drawn: :live}) do
      %Rows{head: head} = rows -> %Rows{rows | head: [notice | head]}
      other -> {:safe, [notice, Phoenix.HTML.Safe.to_iodata(other)]}
    end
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
      # Each column read once, its values as they are: a cell's text is written and escaped
      # as its row is drawn, so a live range writes only the cells it draws (#440). Read
      # here when nothing is held; given held rows, only once a row isn't held (#465).
      cells: if(is_nil(assigns[:held]), do: Enum.map(columns, &Columns.read(table, &1))),
      identity: identity && {identity, Columns.read(table, identity)},
      select: identity && Client.events(context, "select"),
      id: identity && Context.id(context, "r") <> "-",
      # The selection the context carries (spec/03 §1.7.7): the columns it names, read
      # once, and `nil` with none, so a render with nothing selected reads nothing more.
      selection: Selection.read(context, table),
      # Where each row's content lies (#439): the chunks the table reads, each with the
      # rows of the table it holds, read once, so a row's version is a lookup.
      chunks: chunks(table),
      # Each row's remove control (spec/05 §6.8): with an identity and its words, where
      # the viewer may change the rows; its event builder and, socketless with the host's
      # links, the POST form it is sent by.
      remove: remove(context, settings, identity)
    }

    # What every row's markup reads besides its own content and mark (#439): the instance
    # its select event and id name, whether events work, the columns, the identity field
    # and the remove control. The rows the runtime holds (macaw_component's `held` assign,
    # #465) are by this scope and a row's version: a row whose pair is held takes the held
    # markup and isn't drawn.
    scope = {context.instance, shared.encode, columns, identity, remove_scope(shared.remove)}
    shared = Map.merge(shared, %{scope: scope, held: assigns[:held]})

    # Each row keyed (#434): `{key, version, markup}` in the order drawn, the keys unique
    # within the render, which the set of identities drawn so far makes so.
    # In `:live`, the rows of its range alone (#435); elsewhere, every row.
    range = range(context, settings["first"], size)

    rows =
      case {order(table, delivery, sort, settings["order"], context), range} do
        {:delivered, nil} ->
          rows_from(0, size, shared, %{})

        {:delivered, {from, count, _total}} ->
          rows_from(from, from + count, shared, %{})

        {{present, missing}, nil} ->
          {rows, seen} = rows_at(present, shared, %{})
          {rest, _seen} = rows_at(missing, shared, seen)
          rows ++ rest

        {{present, missing}, {from, count, _total}} ->
          {rows, _seen} = rows_at(Enum.slice(present ++ missing, from, count), shared, %{})
          rows
      end
      |> drawn(shared, table, columns)

    head = [
      ~s(<table class="mw-table"><caption>),
      escape(settings["caption"]),
      "</caption><thead><tr>",
      Enum.map(columns, &header(&1, sort, settings["order"], context)),
      remove_header(shared.remove),
      "</tr></thead>"
    ]

    {opening, gap_before, gap_after, tail} = gaps(range)

    %Rows{
      head: [head | opening],
      gap_before: gap_before,
      rows: rows,
      gap_after: gap_after,
      tail: [tail | remove_form(shared.remove)],
      range: range,
      scope: scope
    }
  end

  # A live table's range (#435): the rows its height shows at 32 px a row, as its budget
  # counts them, and an overscan of half as many (at least 5) on each side, a window from
  # the overscan before its `first` row, kept whole at the end; `{from, count, total}` in
  # drawn order. `nil` where every row is drawn: in every other mode, and for rows the
  # window holds.
  defp range(%Context{mode: :live, size: {_w, h}}, first, total) do
    visible = max(1, trunc(h / 32))
    over = max(5, div(visible, 2))
    window = visible + 2 * over
    first = if is_number(first), do: trunc(first), else: 0

    if total <= window,
      do: nil,
      else: {(first - over) |> min(total - window) |> max(0), window, total}
  end

  defp range(_context, _first, _total), do: nil

  # The parts around the rows, `{head's end, before, after, tail}`: with every row drawn,
  # the rows' `<tbody>` in the head and the tail; with a range, the rows' `<tbody>` between
  # an empty `<tbody>` before and after it, each counting the rows it stands for, for a
  # client to size (no inline style), outside the rows' `<tbody>` so its striping is its
  # own, each a part of its own so moving the range changes them and not the head.
  defp gaps(nil), do: {"<tbody>", [], [], "</tbody></table>"}

  defp gaps({from, count, total}),
    do: {[], [gap(from), "<tbody>"], ["</tbody>", gap(total - from - count)], "</table>"}

  defp gap(rows),
    do: [
      ~s(<tbody class="mw-gap" data-mw-gap="),
      Integer.to_string(rows),
      ~s(" aria-hidden="true"></tbody>)
    ]

  # The chunks the table reads, `{first row, end, version, first row in the chunk}`, rows
  # `first` up to `end` of the table, in order.
  defp chunks(table) do
    {views, _end} =
      Enum.map_reduce(Table.chunks(table), 0, fn {chunk, first, count}, start ->
        {{start, start + count, Chunk.version(chunk), first}, start + count}
      end)

    views
  end

  # A row's content version (#439): its chunk's version, its place in the chunk and its
  # selection mark, or `nil` where its chunk has no version.
  defp version([{start, stop, version, first} | _rest], i, mark) when i >= start and i < stop,
    do: version && {version, first + i - start, mark}

  defp version([_view | rest], i, mark), do: version(rest, i, mark)

  # The rows in delivered order, walked with a counter.
  defp rows_from(i, size, _shared, _seen) when i == size, do: []

  defp rows_from(i, size, shared, seen) do
    {row, seen} = row(i, shared, seen)
    [row | rows_from(i + 1, size, shared, seen)]
  end

  defp rows_at(indexes, shared, seen), do: Enum.map_reduce(indexes, seen, &row(&1, shared, &2))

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

  # A row's keyed part, `{key, version, markup}`, and the identities drawn so far. Its key,
  # mark and version are read whether or not it is held (#465); its markup is drawn only
  # when the runtime doesn't hold it by the render's scope and its version.
  defp row(i, %{identity: identity} = shared, seen) do
    case identity && {elem(identity, 0), Columns.at(elem(identity, 1), i)} do
      {field, value} when value != nil and value != false ->
        spelled = Text.value(value)
        mark = Selection.at(shared.selection, i)
        version = version(shared.chunks, i, mark)

        markup =
          case held(shared, version) do
            nil when shared.cells != nil -> identified(i, shared, field, value, spelled, mark)
            nil -> {:draw, i, mark}
            held -> held
          end

        # Keyed by its identity's spelling, which its id already spells; an identity
        # drawn already keys the row by its position, so no two rows share a key.
        if is_map_key(seen, spelled),
          do: {{i, version, markup}, seen},
          else: {{spelled, version, markup}, Map.put(seen, spelled, true)}

      _ ->
        mark = Selection.at(shared.selection, i)
        version = version(shared.chunks, i, mark)

        markup =
          case held(shared, version) do
            nil when shared.cells != nil -> plain(i, shared, mark)
            nil -> {:draw, i, mark}
            held -> held
          end

        {{i, version, markup}, seen}
    end
  end

  # Given held rows, the rows not held, each left as `{:draw, i, mark}`, drawn once the
  # columns are read, and read only if a row isn't held (#465). With nothing held, every
  # row was drawn as it was walked.
  defp drawn(rows, %{cells: nil} = shared, table, columns) do
    if Enum.any?(rows, &match?({_key, _version, {:draw, _i, _mark}}, &1)) do
      shared = %{shared | cells: Enum.map(columns, &Columns.read(table, &1))}

      Enum.map(rows, fn
        {key, version, {:draw, i, mark}} -> {key, version, draw(i, shared, mark)}
        row -> row
      end)
    else
      rows
    end
  end

  defp drawn(rows, _shared, _table, _columns), do: rows

  # A row drawn after its walk: with an identity or without one, as the walk draws it.
  defp draw(i, %{identity: identity} = shared, mark) do
    case identity && {elem(identity, 0), Columns.at(elem(identity, 1), i)} do
      {field, value} when value != nil and value != false ->
        identified(i, shared, field, value, Text.value(value), mark)

      _ ->
        plain(i, shared, mark)
    end
  end

  # A row with no identity, drawn: its mark and its cells.
  defp plain(i, shared, mark),
    do: ["<tr", Selection.attributes(mark), ?> | cells_at(shared.cells, i, [], [])]

  # The markup the runtime holds for a row (#465), by the render's scope and the row's
  # version, or `nil`: none for a row of no version, whose markup is never reused, nor with
  # nothing held.
  defp held(%{held: nil}, _version), do: nil
  defp held(_shared, nil), do: nil
  defp held(%{held: held, scope: scope}, version), do: Map.get(held, {scope, version})

  # A row with an identity, drawn: its select button in its first cell, its id from its
  # identity, its mark, and its remove control.
  defp identified(i, shared, field, value, spelled, mark) do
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

    [
      ~s(<tr id="),
      id,
      ?",
      Selection.attributes(mark),
      ?>
      | cells_at(shared.cells, i, select, remove_cell(shared.remove, picked, value, escaped))
    ]
  end

  # A row's cells, the select button in the first shown one and its remove control after
  # the last; walked once, with no index. A column the table doesn't have is an empty cell
  # in every row.
  defp cells_at([], _i, _select, remove), do: [remove, "</tr>"]

  defp cells_at([column | rest], i, select, remove),
    do: ["<td>", select, cell(Columns.at(column, i)), "</td>" | cells_at(rest, i, remove)]

  defp cells_at([], _i, remove), do: [remove, "</tr>"]

  defp cells_at([column | rest], i, remove),
    do: ["<td>", cell(Columns.at(column, i)), "</td>" | cells_at(rest, i, remove)]

  # The remove control's facts (spec/05 §6.8): `nil` with no identity, no words, or a
  # viewer the core says may not change the rows; else its words escaped once, its event
  # builder, and the POST form it is sent by with no socket, `nil` for none.
  defp remove(_context, _settings, nil), do: nil

  defp remove(context, settings, _identity) do
    words = settings["remove"] || ""
    changes = settings["changes"] || %{"writable" => true, "form" => nil}

    if words != "" and changes["writable"] and Mode.allows?(context.mode, :events) do
      %{
        words: escape(words),
        events: Client.events(context, "remove"),
        context: context,
        form: changes["form"] && Map.put(changes["form"], "id", Context.id(context, "remove"))
      }
    end
  end

  defp remove_scope(nil), do: nil
  defp remove_scope(remove), do: {remove.words, remove.form}

  defp remove_header(nil), do: []

  defp remove_header(remove),
    do: [~s(<th scope="col"><span class="mw-hidden">), remove.words, "</span></th>"]

  # A row's remove control, in a cell of its own: a button sending `remove` with the row's
  # identity, named by the words and the identity, or a POST form sending the same event.
  defp remove_cell(nil, _picked, _value, _escaped), do: []

  defp remove_cell(%{form: nil} = remove, picked, _value, escaped) do
    [
      ~s(<td class="mw-remove"><button type="button"),
      Client.row_event(remove.events, value: picked),
      ~s( aria-label="),
      remove.words,
      " ",
      escaped,
      ~s(">),
      remove.words,
      "</button></td>"
    ]
  end

  defp remove_cell(%{form: form} = remove, _picked, value, escaped) do
    {_name, payload} =
      List.keyfind(
        Client.event(remove.context, "remove", value: picked(value, Text.value(value))),
        Client.event_attribute(),
        0
      )

    [
      ~s(<td class="mw-remove"><button type="submit" form="),
      form["id"],
      ~s(" name="mw" value="),
      escape(payload),
      ~s(" aria-label="),
      remove.words,
      " ",
      escaped,
      ~s(">),
      remove.words,
      "</button></td>"
    ]
  end

  # The one POST form every row's remove button submits with no socket, after the table:
  # the page's address and the fields every POST carries, written once, each button
  # naming it and carrying its row's event as `mw`.
  defp remove_form(%{form: %{"action" => action, "hidden" => hidden, "id" => id}}) do
    [
      ~s(<form class="mw-remove-form" id="),
      id,
      ~s(" method="post" action="),
      escape(action),
      ~s(">),
      for({name, text} <- hidden, do: hidden(name, text)),
      "</form>"
    ]
  end

  defp remove_form(_remove), do: []

  defp hidden(name, value),
    do: [~s(<input type="hidden" name="), escape(name), ~s(" value="), escape(value), ~s(">)]

  # A cell's text, escaped as iodata; a column the table doesn't have reads `nil`.
  defp cell(nil), do: []
  defp cell(value), do: escape(Text.value(value))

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

  # The order the rows slot asks its source for (spec/05 §6.1): the sort column in the
  # sort direction, so a delivery capped at the budget holds the first rows in it.
  @impl true
  def order("rows", %{"sort" => sort, "order" => direction}) when sort != "",
    do: [{sort, if(direction == "desc", do: :desc, else: :asc)}]

  def order(_slot, _settings), do: []

  # What the rows slot's request reads (#441): `order/2` reads the sort and its direction,
  # `budget/3` none, so any other setting changes the markup alone.
  @impl Macaw.RequestReads
  def request_reads("rows"), do: ["sort", "order"]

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
