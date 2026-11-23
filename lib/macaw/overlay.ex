defmodule Macaw.Overlay do
  @moduledoc """
  One visitor's changes to one source's rows (spec/13 §3, #453): the rows added and the
  rows removed for this visitor only. It is a pure value, held in the visitor's
  `%Macaw.State{}` at `:session` scope, and never written to the source: another visitor
  sees the source's rows as they are, and by default a reload starts from them again.

  **Readers see the source's rows with the overlay applied,** packed and columnar
  (`read/4`): each removed row is retracted from the delivery's packed table by its
  identity (`Macaw.Data.Table.apply/2`), and the added rows are appended as packed chunks
  (`Macaw.Data.Table.append/2`), so the source's rows are never decoded and no map is built
  per row of the source. The added rows are held packed, each a chunk of its own, so a read
  picks the ones a request's params select by their chunks and copies nothing.

  **Every row is judged before it is held** (`add/3`): its fields against the source's
  schema (a field it lacks `:unknown_key`, an identity field with no value `:required`, a
  value not of its type `{:type, type}`, a category value outside its declared values
  `{:not_allowed, value}`), then by the host's row rules (`Macaw.Overlay.Policy`). Each
  refusal is a fault at `[:row, field | path]`, so a form shows it at its field.
  """

  alias Macaw.Data.{Schema, Table}
  alias Macaw.Layers.Fault
  alias Macaw.Overlay.Policy
  alias Macaw.State.Text

  @enforce_keys [:source, :schema, :identity, :header]
  defstruct [:source, :schema, :identity, :header, added: [], removed: %{}]

  @typedoc """
  An overlay: `source` the source's name, `schema` its schema, `identity` its identity
  fields, `header` its fields as `{name, type}` in name order, the columns every added row
  is packed in; `added` the added rows in the order added, each `{key, table}`, its
  identity's key and a one-row packed table; `removed` the source's removed rows, each its
  identity's key to the identity, a map of field to value.
  """
  @type t :: %__MODULE__{
          source: String.t(),
          schema: Schema.t(),
          identity: [String.t(), ...],
          header: [{String.t(), atom()}],
          added: [{list(), Table.t()}],
          removed: %{list() => map()}
        }

  @doc """
  An empty overlay of the source `name` of `schema`: `{:ok, overlay}`, or
  `{:error, [{[], {:no_identity, name}}]}` for a schema that declares no identity, whose
  rows can't be told apart to remove.

      iex> schema = Macaw.Data.Schema.new!(%{"name" => %{type: :text, identity: true}})
      iex> {:ok, overlay} = Macaw.Overlay.new("birds", schema)
      iex> Macaw.Overlay.empty?(overlay)
      true
      iex> Macaw.Overlay.new("birds", Macaw.Data.Schema.new!(%{"v" => %{type: :number}}))
      {:error, [{[], {:no_identity, "birds"}}]}
  """
  @spec new(String.t(), Schema.t()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(name, %Schema{} = schema) when is_binary(name) do
    case Schema.identity(schema) do
      [] ->
        {:error, [{[], {:no_identity, name}}]}

      identity ->
        header =
          schema.fields
          |> Enum.map(fn {field, description} -> {to_string(field), description.type} end)
          |> Enum.sort()

        {:ok,
         %__MODULE__{
           source: name,
           schema: schema,
           identity: Enum.map(identity, &to_string/1),
           header: header
         }}
    end
  end

  @doc "Whether the overlay holds no change."
  @spec empty?(t()) :: boolean()
  def empty?(%__MODULE__{added: added, removed: removed}),
    do: added == [] and map_size(removed) == 0

  @doc "How many changes the overlay holds: its added rows and its removed ones."
  @spec size(t()) :: non_neg_integer()
  def size(%__MODULE__{added: added, removed: removed}), do: length(added) + map_size(removed)

  @doc """
  The overlay with `row` added, judged first (spec/13 §3.2): `{:ok, overlay}`, or
  `{:error, faults}` with nothing added, each at `[:row, field | path]`.

  `row` maps each field to its value, a term of the field's type, as the wire and a form
  read it at the edge; a field left out is `nil`. Its faults, at once: a row that isn't a
  map, `{[:row], {:type, :map}}`; a field the schema lacks, `:unknown_key`; an identity
  field with no value, `:required`; a value not of its type, `{:type, type}`; a category
  value outside its declared values, `{:not_allowed, value}`; a row whose identity the
  overlay has added already, `{:duplicate, identity}` at `[:row, field]` of its first
  identity field; and an overlay holding the policy's `max` changes, `{[:row], {:limit,
  :changes, max}}`. A row that passes is judged by the policy's `rules`, whose faults are
  read at `[:row | path]`; rules that answer neither `:ok` nor `{:error, faults}` are
  `{[:row], {:rules, :answer}}`. A row whose identity a removed row of the source has is
  added: it is the visitor's new row, and the source's stays removed.
  """
  @spec add(t(), term(), Policy.t()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def add(%__MODULE__{} = overlay, row, %Policy{} = policy) do
    with {:ok, row} <- typed(overlay, row),
         :ok <- room(overlay, policy),
         :ok <- fresh(overlay, row),
         :ok <- rules(policy, row) do
      key = key(overlay, row)
      columns = for {field, type} <- overlay.header, do: {field, type, [Map.get(row, field)]}
      {:ok, %{overlay | added: overlay.added ++ [{key, Table.new!(columns)}]}}
    end
  end

  @doc """
  The overlay with the row of `identity` removed (spec/13 §3.3): `{:ok, overlay}`, or
  `{:error, faults}` with nothing removed. An added row of that identity is dropped from
  the overlay; any other is a source row, retracted from every read.

  `identity` is a map of each identity field to its value, or, for a source of one
  identity field, the value itself. Its faults: an identity of no field's value,
  `{[:identity], :required}` at the field's path `[:identity, field]`; a value not of its
  field's type, `{:type, type}` there; and a full overlay, `{[:identity], {:limit,
  :changes, max}}`. Removing a row already removed changes nothing.
  """
  @spec remove(t(), term(), Policy.t()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def remove(%__MODULE__{identity: [field]} = overlay, value, policy)
      when not is_map(value),
      do: remove(overlay, %{field => value}, policy)

  def remove(%__MODULE__{} = overlay, %{} = identity, %Policy{} = policy)
      when not is_struct(identity) do
    faults =
      for field <- overlay.identity,
          fault <- identity_fault(overlay, field, entry(identity, field)),
          do: fault

    with [] <- faults do
      ident = Map.new(overlay.identity, &{&1, entry(identity, &1)})
      key = key(overlay, ident)

      cond do
        List.keymember?(overlay.added, key, 0) ->
          {:ok, %{overlay | added: List.keydelete(overlay.added, key, 0)}}

        Map.has_key?(overlay.removed, key) ->
          {:ok, overlay}

        size(overlay) >= policy.max ->
          {:error, [{[:identity], {:limit, :changes, policy.max}}]}

        true ->
          {:ok, %{overlay | removed: Map.put(overlay.removed, key, ident)}}
      end
    else
      faults -> {:error, faults}
    end
  end

  def remove(%__MODULE__{}, _other, %Policy{}), do: {:error, [{[:identity], {:type, :map}}]}

  @doc "The overlay with every change taken back: the source's rows as they are."
  @spec clear(t()) :: t()
  def clear(%__MODULE__{} = overlay), do: %{overlay | added: [], removed: %{}}

  @doc """
  A delivery's packed table with the overlay applied (spec/13 §3.4): `{:ok, table}`, or
  `{:error, faults}`.

  Each removed row is retracted by its identity from `table`, and a removed row the table
  doesn't hold (one the request's params or window left out) is left as it is. Then each
  added row the request's params select is appended: a param `filters` maps to a field
  selects the added rows whose field equals its value (each of its values, for a list),
  `nil` selecting every row; a param it maps to `nil` selects every row. The rows are
  appended after the source's; finishing orders, trims and reduces them with the rest
  (spec/06 §3.5). An empty overlay answers `table` as it is.

  The table's columns must be the overlay's: a column of another type, or another set of
  columns, is `{[:overlay], {:columns, expected, given}}`, each a list of `{name, type}`;
  a table of a source's chunks laid by its window (one with an origin) is `{[:overlay],
  :origin}`, since the rows the visitor added belong to no slot of the source's.
  """
  @spec read(t(), Table.t(), map(), map()) :: {:ok, Table.t()} | {:error, [Fault.t(), ...]}
  def read(%__MODULE__{} = overlay, table, filters, params) do
    if empty?(overlay) do
      {:ok, table}
    else
      header = for name <- Table.names(table), do: {name, Table.column_type(table, name)}

      cond do
        # A delivery of no rows packs into a table of no columns: the visitor's own rows
        # are the read, under the overlay's columns.
        header == [] and Table.size(table) == 0 ->
          {:ok, picked(overlay, overlay.header, filters, params) || table}

        Enum.sort(header) != overlay.header ->
          {:error, [{[:overlay], {:columns, overlay.header, Enum.sort(header)}}]}

        Table.origin(table) != nil ->
          {:error, [{[:overlay], :origin}]}

        true ->
          table |> retracted(overlay) |> appended(overlay, header, filters, params)
      end
    end
  end

  defp retracted(table, %__MODULE__{removed: removed}) when map_size(removed) == 0, do: table

  # One identity field in a form whose buffers can be searched (text, binary, int64, a
  # dictionary): each removed row found by matching its identity's bytes in the column's
  # buffers, never reading the column's values, and cut out by slices of the table, which
  # copy nothing. Any other form is retracted by `Table.apply/2`.
  defp retracted(table, %__MODULE__{identity: [field]} = overlay) do
    keys = for {[key], _identity} <- overlay.removed, do: key

    case found(Table.packed(table, field), keys) do
      {:ok, []} -> table
      {:ok, rows} -> cut(table, rows |> Enum.uniq() |> Enum.sort())
      :unsearchable -> applied(table, overlay)
    end
  end

  defp retracted(table, overlay), do: applied(table, overlay)

  # The table's rows holding any of `keys`, by each piece's buffers: `{:ok, rows}` or
  # `:unsearchable` for a form none of the searches reads.
  defp found(pieces, keys) do
    {rows, _base} =
      Enum.reduce_while(pieces, {[], 0}, fn {encoding, offset, count}, {rows, base} ->
        case piece_rows(encoding, offset, count, keys) do
          :unsearchable -> {:halt, {:unsearchable, base}}
          found -> {:cont, {Enum.map(found, &(&1 - offset + base)) ++ rows, base + count}}
        end
      end)

    if rows == :unsearchable, do: :unsearchable, else: {:ok, rows}
  end

  # An empty string takes no bytes, so it has none to match: such a key is retracted by
  # `Table.apply/2`.
  defp piece_rows({form, offsets, data, validity}, offset, count, keys)
       when form in [:text, :binary] do
    if "" in keys,
      do: :unsearchable,
      else: text_rows(offsets, data, validity, offset, count, keys)
  end

  defp piece_rows({:int64, data, validity}, offset, count, keys) do
    int64_rows(data, validity, offset, count, keys)
  end

  defp piece_rows({:dictionary, codes, validity, dictionary, nil}, offset, count, keys) do
    if "" in keys,
      do: :unsearchable,
      else: dictionary_rows(codes, validity, dictionary, offset, count, keys)
  end

  defp piece_rows(_encoding, _offset, _count, _keys), do: :unsearchable

  defp text_rows(offsets, data, validity, offset, count, keys) do
    for key <- keys,
        is_binary(key),
        slot <- text_slots(offsets, data, key, offset, count),
        present?(validity, slot),
        do: slot
  end

  defp int64_rows(data, validity, offset, count, keys) do
    for key <- keys,
        is_integer(key),
        {at, 8} <- matches(data, <<key::little-signed-64>>),
        rem(at, 8) == 0,
        slot = div(at, 8),
        slot >= offset and slot < offset + count,
        present?(validity, slot),
        do: slot
  end

  defp dictionary_rows(codes, validity, {offsets, data}, offset, count, keys) do
    entries = div(byte_size(offsets), 4) - 1

    for key <- keys,
        is_binary(key),
        code <- text_slots(offsets, data, key, 0, entries),
        {at, 4} <- matches(codes, <<code::little-32>>),
        rem(at, 4) == 0,
        slot = div(at, 4),
        slot >= offset and slot < offset + count,
        present?(validity, slot),
        do: slot
  end

  # The slots of a text buffer whose string is `key`: each match of its bytes in `data`
  # that starts a slot and ends it, the slot found by bisecting the offsets.
  defp text_slots(offsets, data, key, offset, count) do
    size = byte_size(key)

    for {at, ^size} <- matches(data, key),
        slot = bisect(offsets, at, offset, offset + count),
        slot != nil,
        offset_at(offsets, slot + 1) == at + size,
        do: slot
  end

  # Every place `key`'s bytes lie in `data`, overlapping ones too: `:binary.matches/2`
  # answers matches that don't overlap, so a match across a slot's boundary could hide the
  # one at the slot itself (an int64 -1 after -19, the text "aa" in "a" "aa").
  defp matches(data, key), do: matches(data, key, 0, byte_size(data), [])

  defp matches(_data, key, from, size, found) when from + byte_size(key) > size,
    do: Enum.reverse(found)

  defp matches(data, key, from, size, found) do
    case :binary.match(data, key, scope: {from, size - from}) do
      {at, length} -> matches(data, key, at + 1, size, [{at, length} | found])
      :nomatch -> Enum.reverse(found)
    end
  end

  # The slot in `from..to - 1` whose offset is `at`, or `nil`.
  defp bisect(_offsets, _at, from, to) when from >= to, do: nil

  defp bisect(offsets, at, from, to) do
    mid = div(from + to, 2)

    case offset_at(offsets, mid) do
      ^at -> first_at(offsets, at, mid, from)
      lower when lower < at -> bisect(offsets, at, mid + 1, to)
      _higher -> bisect(offsets, at, from, mid)
    end
  end

  # Empty strings before a slot share its offset: the slot is the last of them, the one
  # whose string starts there and isn't empty, which the end check confirms.
  defp first_at(offsets, at, slot, _from) do
    if offset_at(offsets, slot + 1) == at and slot + 1 < div(byte_size(offsets), 4) - 1,
      do: first_at(offsets, at, slot + 1, slot),
      else: slot
  end

  defp offset_at(offsets, slot) do
    <<value::little-signed-32>> = :binary.part(offsets, slot * 4, 4)
    value
  end

  defp present?(validity, slot) do
    byte = div(slot, 8)

    byte < byte_size(validity) and
      Bitwise.band(:binary.at(validity, byte), Bitwise.bsl(1, rem(slot, 8))) != 0
  end

  # The table without the rows given, in order: the runs between them, sliced and joined.
  defp cut(table, rows) do
    size = Table.size(table)

    {runs, last} =
      Enum.reduce(rows, {[], 0}, fn row, {runs, start} ->
        {if(row > start, do: [{start, row - start} | runs], else: runs), row + 1}
      end)

    runs = Enum.reverse(if last < size, do: [{last, size - last} | runs], else: runs)

    case runs do
      [] ->
        Table.slice(table, 0, 0)

      [{start, count} | rest] ->
        Enum.reduce(rest, Table.slice(table, start, count), fn {s, c}, acc ->
          {:ok, joined} = Table.append(acc, Table.slice(table, s, c))
          joined
        end)
    end
  end

  defp applied(table, overlay) do
    change = %{
      insert: [],
      retract: Map.values(overlay.removed),
      replace: [],
      schema: overlay.schema,
      settled: nil,
      thinned: false
    }

    # A removed row this delivery doesn't hold is answered `:not_held`: it is left out of
    # the request, and so of the read already.
    {table, _not_held, _unheld} = Table.apply(table, change)
    table
  end

  defp appended(table, overlay, header, filters, params) do
    case picked(overlay, header, filters, params) do
      nil ->
        {:ok, table}

      added ->
        {:ok, joined} = Table.append(table, added)
        {:ok, joined}
    end
  end

  # The added rows the params select, as a table of their chunks under `header`, or `nil`.
  defp picked(%__MODULE__{added: []}, _header, _filters, _params), do: nil

  defp picked(overlay, header, filters, params) do
    selects =
      for {param, field} <- filters,
          field != nil,
          value = Map.get(params, param),
          value != nil,
          do: {field, List.wrap(value)}

    chunks =
      for {_key, row} <- overlay.added,
          Enum.all?(selects, fn {field, values} -> one(row, field) in values end),
          chunk <- Table.chunks(row),
          do: chunk

    case chunks do
      [] ->
        nil

      chunks ->
        {:ok, added} = Table.from_chunks(header, chunks)
        added
    end
  end

  @doc """
  The values the overlay's added rows hold in `field`, each spelled as a legal value is
  (a category's atom by its spelling), a set: the values a visitor's own rows add to a
  field's legal values (spec/07 §2.2), so a filter offers and takes them for this visitor.
  `nil` values are left out.
  """
  @spec values(t(), String.t()) :: MapSet.t()
  def values(%__MODULE__{added: added}, field) do
    for {_key, row} <- added,
        value = one(row, field),
        value != nil,
        into: MapSet.new(),
        do: Macaw.Surface.Legal.spelled(value)
  end

  # One packed row's value of a field, read where it lies.
  defp one(row, field), do: Table.fold_column(row, field, nil, fn value, _acc -> value end)

  @doc """
  The overlay as text, for a carrier that holds text (spec/13 §3.5): a map of `"added"`,
  each added row's fields as persistence writes them (spec/03 §3.2), and `"removed"`, each
  removed row's identity the same way, both in the order held. `load/3` reads it back.
  """
  @spec dump(t()) :: %{String.t() => [%{String.t() => String.t()}]}
  def dump(%__MODULE__{} = overlay) do
    added =
      for {_key, row} <- overlay.added do
        Map.new(overlay.header, fn {field, type} ->
          {field, text(type, field, overlay, one(row, field))}
        end)
      end

    removed =
      for {_key, identity} <- Enum.sort(overlay.removed) do
        Map.new(identity, fn {field, value} ->
          {field, text(type_of(overlay, field), field, overlay, value)}
        end)
      end

    %{"added" => added, "removed" => removed}
  end

  defp text(type, field, overlay, value) do
    {:ok, text} = Text.write(shape(overlay, field, type), value)
    text
  end

  @doc """
  An overlay read back from `dump/1`'s text: `{:ok, overlay, dropped}`. The text is
  untrusted, as a carrier's always is (spec/03 §3.2), so each row is read by its fields'
  types and judged as `add/3` judges it, rules and all, and each identity as `remove/3`
  does; one that can't be used is dropped, its faults in `dropped` at `[:added, i | path]`
  or `[:removed, i | path]`, and the rest are held. Text that isn't `dump/1`'s shape is
  `{[], {:type, :overlay}}` in `dropped`, and nothing is held. `overlay` is the empty
  overlay it is read into.
  """
  @spec load(t(), term(), Policy.t()) :: {:ok, t(), [Fault.t()]}
  def load(%__MODULE__{} = overlay, %{"added" => added, "removed" => removed}, %Policy{} = policy)
      when is_list(added) and is_list(removed) do
    {overlay, dropped} =
      added
      |> Enum.with_index()
      |> Enum.reduce({overlay, []}, fn {text, i}, {acc, dropped} ->
        with {:ok, row} <- read_row(acc, text),
             {:ok, next} <- add(acc, row, policy) do
          {next, dropped}
        else
          {:error, faults} -> {acc, dropped ++ at([:added, i], faults)}
        end
      end)

    {overlay, dropped} =
      removed
      |> Enum.with_index()
      |> Enum.reduce({overlay, dropped}, fn {text, i}, {acc, dropped} ->
        with {:ok, identity} <- read_identity(acc, text),
             {:ok, next} <- remove(acc, identity, policy) do
          {next, dropped}
        else
          {:error, faults} -> {acc, dropped ++ at([:removed, i], faults)}
        end
      end)

    {:ok, overlay, dropped}
  end

  def load(%__MODULE__{} = overlay, _other, %Policy{}),
    do: {:ok, overlay, [{[], {:type, :overlay}}]}

  @doc """
  A row's fields read from text by the source's schema, as a form sends them and
  persistence writes them (spec/03 §3.2): `{:ok, row}`, or `{:error, faults}`, each at
  `[:row, field]`. The empty string, and a field left out, is `nil`; text not of its
  field's type is `{:type, type}`; a field the schema lacks `:unknown_key`. A value that
  isn't text is `{:type, :text}`, and text that isn't a map `{[:row], {:type, :map}}`.
  Leading and trailing white space is trimmed, as a visitor types it.
  """
  @spec read_row(t(), term()) :: {:ok, map()} | {:error, [Fault.t(), ...]}
  def read_row(%__MODULE__{} = overlay, %{} = text) when not is_struct(text) do
    unknown =
      for {field, _text} <- text,
          not List.keymember?(overlay.header, to_string(field), 0),
          do: {[:row, to_string(field)], :unknown_key}

    {row, faults} =
      Enum.reduce(overlay.header, {%{}, []}, fn {field, type}, {row, faults} ->
        identity? = field in overlay.identity

        case Map.get(text, field) do
          nil when identity? ->
            {row, [{[:row, field], :required} | faults]}

          nil ->
            {Map.put(row, field, nil), faults}

          given when is_binary(given) ->
            case Text.read(shape(overlay, field, type), String.trim(given)) do
              {:ok, nil} when identity? ->
                {row, [{[:row, field], :required} | faults]}

              {:ok, value} ->
                {Map.put(row, field, value), faults}

              :error ->
                {row, [{[:row, field], {:type, type}} | faults]}
            end

          _other ->
            {row, [{[:row, field], {:type, :text}} | faults]}
        end
      end)

    case Fault.sort(unknown ++ faults) do
      [] -> {:ok, row}
      all -> {:error, all}
    end
  end

  def read_row(%__MODULE__{}, _other), do: {:error, [{[:row], {:type, :map}}]}

  defp read_identity(overlay, %{} = text) when not is_struct(text) do
    Enum.reduce_while(overlay.identity, {:ok, %{}}, fn field, {:ok, acc} ->
      with given when is_binary(given) <- Map.get(text, field),
           {:ok, value} when value != nil <-
             Text.read(shape(overlay, field, type_of(overlay, field)), given) do
        {:cont, {:ok, Map.put(acc, field, value)}}
      else
        _bad -> {:halt, {:error, [{[:identity, field], {:type, type_of(overlay, field)}}]}}
      end
    end)
  end

  defp read_identity(_overlay, _other), do: {:error, [{[:identity], {:type, :map}}]}

  defp at(prefix, faults), do: for({path, reason} <- faults, do: {prefix ++ path, reason})

  # -- judging a row --------------------------------------------------------------------

  # A row's fields by the schema: each value of its type and among its values, an
  # identity field given, no field the schema lacks.
  defp typed(overlay, %{} = row) when not is_struct(row) do
    unknown =
      for {field, _value} <- row,
          not List.keymember?(overlay.header, to_string(field), 0),
          do: {[:row, to_string(field)], :unknown_key}

    {typed, faults} =
      Enum.reduce(overlay.header, {%{}, []}, fn {field, _type}, {typed, faults} ->
        case judged(overlay, field, entry(row, field)) do
          {:ok, value} -> {Map.put(typed, field, value), faults}
          {:error, reason} -> {typed, [{[:row, field], reason} | faults]}
        end
      end)

    case Fault.sort(unknown ++ faults) do
      [] -> {:ok, typed}
      all -> {:error, all}
    end
  end

  defp typed(_overlay, _other), do: {:error, [{[:row], {:type, :map}}]}

  # A field's value judged as a state of its type and declared values is: `{:ok, value}`,
  # the literal read (a category's atom as its spelling), or `{:error, reason}`.
  defp judged(overlay, field, nil) do
    if field in overlay.identity, do: {:error, :required}, else: {:ok, nil}
  end

  defp judged(overlay, field, value),
    do: Macaw.State.Source.judge(shape(overlay, field, type_of(overlay, field)), value)

  defp identity_fault(overlay, field, value) do
    case judged(overlay, field, value) do
      {:ok, _value} -> []
      {:error, reason} -> [{[:identity, field], reason}]
    end
  end

  defp room(overlay, policy) do
    if size(overlay) >= policy.max,
      do: {:error, [{[:row], {:limit, :changes, policy.max}}]},
      else: :ok
  end

  defp fresh(overlay, row) do
    key = key(overlay, row)

    if List.keymember?(overlay.added, key, 0),
      do: {:error, [{[:row, hd(overlay.identity)], {:duplicate, identity(overlay, row)}}]},
      else: :ok
  end

  defp rules(%Policy{rules: rules}, row) do
    case rules.(row) do
      :ok ->
        :ok

      {:error, [_ | _] = faults} ->
        if Enum.all?(faults, &match?({path, _reason} when is_list(path), &1)),
          do: {:error, Fault.sort(for({path, reason} <- faults, do: {[:row | path], reason}))},
          else: {:error, [{[:row], {:rules, :answer}}]}

      _other ->
        {:error, [{[:row], {:rules, :answer}}]}
    end
  end

  # -- shared -------------------------------------------------------------------------

  # A row's identity key: its identity fields' values in order, a float as its integer
  # when it is one, so `140` and `140.0` name one row as the table's identity does.
  defp key(overlay, row), do: for(field <- overlay.identity, do: normal(Map.get(row, field)))

  defp normal(value) when is_float(value) and value == trunc(value), do: trunc(value)
  defp normal(value) when is_atom(value) and value not in [nil, true, false], do: to_string(value)
  defp normal(value), do: value

  defp identity(overlay, row), do: Map.new(overlay.identity, &{&1, Map.get(row, &1)})

  defp type_of(overlay, field) do
    {_field, type} = List.keyfind(overlay.header, field, 0)
    type
  end

  # The shape `Macaw.State.Text` reads and writes a field's text by: its type and values.
  defp shape(overlay, field, type),
    do: %Macaw.State.Source{type: type, values: Schema.values(overlay.schema, field)}

  # A map's entry by name: a string key, or an atom key spelled as it.
  defp entry(map, name) do
    case Map.fetch(map, name) do
      {:ok, value} ->
        value

      :error ->
        Enum.find_value(map, fn {key, value} ->
          if is_atom(key) and Atom.to_string(key) == name, do: {value}
        end)
        |> case do
          {value} -> value
          nil -> nil
        end
    end
  end
end
