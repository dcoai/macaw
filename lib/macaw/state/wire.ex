defmodule Macaw.State.Wire do
  @moduledoc false
  # How a click reaches the host (spec/03 §1.6): the one LiveView event, `"mw-event"`, its
  # params holding the payload macaw_component's `Client.event/3` rendered, read into a
  # `%Macaw.Data.Event{}`. The payload is the viewer's: every fault is a value.
  #
  # This is the wire's inbound edge, and the one place in macaw that reads JSON (#292):
  # every value is read into its term here, by where it goes, so the event holds no JSON
  # spelling. macaw_component's `Client.event/3` writes the same forms on the way out.

  alias Macaw.Data.Event
  alias Macaw.Layers.Color
  alias Macaw.State.Apply
  alias Macaw.Surface.Validated

  @limit 8192
  @keys ~w(instance name value identity)

  # The window's keys on the wire (spec/03 §1.2) and a box's: fixed tables, so no atom is
  # made.
  @window %{"last" => :last, "from" => :from, "to" => :to, "as_of" => :as_of, "box" => :box}
  @window_times [:from, :to, :as_of]
  @box %{"west" => :west, "south" => :south, "east" => :east, "north" => :north}

  # The types whose term JSON can't hold, each read from its one wire form, in type order.
  @read [:time, :point, :color]

  @doc false
  # Each cell by its instance id, with what an event needs of it: its declared events, the
  # standard states it writes, its actions, and the type of each field its slots' schemas
  # agree on, which an identity's field is read by. Built once, by the static pass, into
  # the validated surface's `events`, so reading an event costs its cell alone.
  @spec cells(String.t(), %{String.t() => Validated.cell()}) :: %{String.t() => map()}
  def cells(surface, cells) do
    for {name, cell} <- cells, into: %{} do
      writes =
        for {state, _type} <- cell.declarations.writes, state in Macaw.State.standard(), do: state

      {"#{surface}-#{name}",
       %{
         cell: name,
         events: cell.declarations.events,
         writes: Enum.sort(writes),
         actions: cell.actions,
         fields: field_types(cell)
       }}
    end
  end

  # A field's type where every schema of the cell's slots that has it gives the same one.
  defp field_types(cell) do
    for {_slot, %{description: %{schema: %Macaw.Data.Schema{fields: fields}}}} <- cell.slots,
        {field, %{type: type}} <- fields do
      {field, type}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {field, types} ->
      case Enum.uniq(types) do
        [type] -> [{field, type}]
        _disagree -> []
      end
    end)
    |> Map.new()
  end

  @doc false
  @spec event(Validated.t(), term(), DateTime.t()) :: {:ok, Event.t()} | {:error, [term(), ...]}
  def event(_validated, %{"mw" => text}, _now) when is_binary(text) and byte_size(text) > @limit,
    do: {:error, [{[:mw], {:limit, :bytes, @limit, byte_size(text)}}]}

  def event(validated, %{"mw" => text}, now) when is_binary(text) do
    case json(text) do
      {:ok, %{} = payload} -> payload(validated, payload, now)
      {:ok, _other} -> {:error, [{[:mw], {:type, :map}}]}
      {:error, _reason} -> {:error, [{[:mw], :json}]}
    end
  end

  def event(_validated, %{"mw" => _not_text}, _now), do: {:error, [{[:mw], :json}]}

  # A payload `read/1` decoded: read as it is, with no second decode.
  def event(validated, {:read, %{} = payload}, now), do: payload(validated, payload, now)
  def event(_validated, _params, _now), do: {:error, [{[], {:type, :event_params}}]}

  @doc false
  # The instance a payload names (spec/03 §1.6), read at this edge so a runtime routing an
  # event among surfaces calls no JSON: `{:ok, instance}`, or `:error` for params that
  # aren't a map holding `"mw"`, a payload over the limit (left unread), text that isn't
  # JSON, a value that isn't an object, and an `instance` missing or not a string.
  @spec named(term()) :: {:ok, String.t()} | :error
  def named(params) do
    case read(params) do
      {:ok, instance, _read} -> {:ok, instance}
      :error -> :error
    end
  end

  @doc false
  # The instance a payload names and the payload decoded, `{:read, payload}`, which
  # `event/3` takes in place of the params, so a runtime routing among surfaces decodes
  # each event once. `:error` for what `named/1` answers `:error` for.
  @spec read(term()) :: {:ok, String.t(), {:read, map()}} | :error
  def read(%{"mw" => text}) when is_binary(text) and byte_size(text) <= @limit do
    case json(text) do
      {:ok, %{"instance" => instance} = payload} when is_binary(instance) ->
        {:ok, instance, {:read, payload}}

      _other ->
        :error
    end
  end

  def read(_params), do: :error

  # The one JSON read of the wire.
  defp json(text), do: JSON.decode(text)

  defp payload(validated, payload, now) do
    unknown = for key <- Map.keys(payload), key not in @keys, do: {[key], :unknown_key}
    cells = validated.events

    {cell, instance} =
      case Map.fetch(payload, "instance") do
        :error -> {nil, [{[:instance], :required}]}
        {:ok, id} when is_map_key(cells, id) -> {Map.fetch!(cells, id), []}
        {:ok, id} -> {nil, [{[:instance], {:unknown_instance, id}}]}
      end

    name =
      case {Map.fetch(payload, "name"), cell} do
        {:error, _cell} ->
          [{[:name], :required}]

        {{:ok, _name}, nil} ->
          []

        {{:ok, name}, cell} ->
          if name in cell.events, do: [], else: [{[:name], {:undeclared, name}}]
      end

    identity = Map.get(payload, "identity")
    i = if identity?(identity), do: [], else: [{[:identity], {:type, :identity}}]
    value = Map.get(payload, "value")

    {identity, value, read} =
      case {cell, name, i} do
        {%{}, [], []} -> terms(validated, cell, payload["name"], identity, value)
        _unread -> {identity, value, []}
      end

    case Macaw.Layers.Fault.sort(unknown ++ instance ++ name ++ i ++ read) do
      [] ->
        Event.new(
          name: payload["name"],
          instance: payload["instance"],
          identity: identity,
          value: value,
          initiator: :visitor,
          time: now
        )

      faults ->
        {:error, faults}
    end
  end

  # `null`, or an object of names to scalars.
  defp identity?(nil), do: true

  defp identity?(%{} = identity),
    do: Enum.all?(identity, fn {field, value} -> field != "" and scalar?(value) end)

  defp identity?(_other), do: false

  defp scalar?(value), do: is_binary(value) or is_number(value) or is_boolean(value)

  # The event's identity and value read into terms (spec/03 §1.6): a window write's value
  # as the window; an identity's field by its schema type, else by the type of a state an
  # action sets from it; the value, or a key of it, by the type of a state an action sets
  # from it. Every fault at once, by path.
  defp terms(validated, cell, name, identity, value) do
    targets = targets(validated, cell, name)
    kind = Apply.write_kind(cell.writes, identity, value)

    {identity, i} =
      case identity do
        nil ->
          {nil, []}

        %{} ->
          read_fields(identity, [:identity], fn field ->
            Map.get(cell.fields, field) || type_at(targets, [:identity, field])
          end)
      end

    {value, v} =
      cond do
        kind == "window" -> window(value)
        Map.has_key?(targets, :value) -> read_at(value, type_at(targets, :value), [:value])
        is_map(value) -> read_fields(value, [:value], &type_at(targets, [:value, &1]))
        true -> {value, []}
      end

    {identity, value, i ++ v}
  end

  # The type each place an action of the event reads is read by: the first, in type order,
  # of the types whose term JSON can't hold among the states it sets from there.
  defp targets(validated, cell, name) do
    state = validated.state

    sets =
      for %{on: ^name, set: set, value: {:event, path}} <- cell.actions,
          %{type: type} = source <- [Map.get(state, set)],
          type in @read,
          do: {path, shape(source)}

    (sets ++ changes(validated, cell, name))
    |> Enum.reduce(%{}, fn {path, shape}, acc ->
      Map.update(acc, path, [shape], &[shape | &1])
    end)
    |> Map.new(fn {path, shapes} ->
      {path, Enum.min_by(shapes, &Enum.find_index(@read, fn t -> t == element(&1) end))}
    end)
  end

  # What an `add` or a `remove` action reads, by its source's schema (spec/13 §3): an
  # added row's fields, each `[:value, field]`, and a removed row's identity, the value
  # itself for one identity field, else each `[:value, field]`.
  defp changes(validated, cell, name) do
    for action <- cell.actions,
        action.on == name,
        {effect, source} <- Map.take(action, [:add, :remove]),
        {:ok, %{description: %{schema: schema}}} <- [Map.fetch(validated.changes, source)],
        place <- places(effect, schema),
        do: place
  end

  defp places(:add, schema) do
    for {field, %{type: type}} <- schema.fields, type in @read, do: {[:value, field], type}
  end

  defp places(:remove, schema) do
    case Macaw.Data.Schema.identity(schema) do
      [field] ->
        for type <- [Map.fetch!(schema.fields, field).type], type in @read, do: {:value, type}

      fields ->
        for field <- fields,
            type = Map.fetch!(schema.fields, field).type,
            type in @read,
            do: {[:value, field], type}
    end
  end

  # A `multi` state's value is a list of values of its type (spec/03 §1.7).
  defp shape(%{multi: true, type: type}), do: {:list, type}
  defp shape(%{type: type}), do: type

  defp element({:list, type}), do: type
  defp element(type), do: type

  defp type_at(targets, path), do: Map.get(targets, path)

  defp read_fields(map, path, type_of) do
    Enum.reduce(map, {map, []}, fn {key, json}, {map, faults} ->
      case read_at(json, type_of.(key), path ++ [key]) do
        {term, []} -> {Map.put(map, key, term), faults}
        {_json, more} -> {map, faults ++ more}
      end
    end)
  end

  # A type JSON holds as it is (text, a number, a category) needs no reading.
  defp read_at(json, {:list, _type}, _path) when json == nil, do: {nil, []}

  defp read_at(json, {:list, type}, path) do
    read = if is_list(json), do: Enum.map(json, &read(type, &1)), else: [:error]

    if Enum.all?(read, &match?({:ok, _term}, &1)),
      do: {Enum.map(read, &elem(&1, 1)), []},
      else: {json, [{path, {:type, {:list, type}}}]}
  end

  defp read_at(json, type, _path) when type not in @read, do: {json, []}

  defp read_at(json, type, path) do
    case read(type, json) do
      {:ok, term} -> {term, []}
      :error -> {json, [{path, {:type, type}}]}
    end
  end

  # One wire form per type: ISO 8601 text with an offset for a time, `[lon, lat]` for a
  # point, CSS color text for a color; `null` is `nil` for each.
  defp read(_type, nil), do: {:ok, nil}

  defp read(:time, text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, time, _offset} -> {:ok, time}
      {:error, _reason} -> :error
    end
  end

  defp read(:point, [lon, lat]) when is_number(lon) and is_number(lat), do: {:ok, {lon, lat}}

  defp read(:color, text) when is_binary(text) do
    case Color.parse(text) do
      %Color{} = color -> {:ok, color}
      nil -> :error
    end
  end

  defp read(_type, _json), do: :error

  # A window's wire form (spec/03 §1.2): `null`, or an object of the five keys, `from` and
  # `to` a number as it arrived or text read as a time, `as_of` a time, and `box` an object
  # of its four bounds. Whether the keys make a window is `apply/2`'s to judge.
  defp window(nil), do: {nil, []}

  defp window(%{} = json) do
    Enum.reduce(json, {%{}, []}, fn {key, value}, {window, faults} ->
      case {Map.fetch(@window, key), value} do
        {:error, _value} ->
          {window, faults ++ [{[:value, key], :unknown_key}]}

        {{:ok, atom}, number} when atom in [:from, :to] and is_number(number) ->
          {Map.put(window, atom, number), faults}

        {{:ok, atom}, _value} when atom in @window_times ->
          case read_at(value, :time, [:value, key]) do
            {time, []} -> {Map.put(window, atom, time), faults}
            {_json, more} -> {window, faults ++ more}
          end

        {{:ok, :box}, %{} = box} ->
          {box, more} = box(box, [:value, key])
          {Map.put(window, :box, box), faults ++ more}

        {{:ok, atom}, _value} ->
          {Map.put(window, atom, value), faults}
      end
    end)
  end

  # A box's bounds as they arrived, each key through the fixed table.
  defp box(json, path) do
    Enum.reduce(json, {%{}, []}, fn {key, value}, {box, faults} ->
      case Map.fetch(@box, key) do
        {:ok, atom} -> {Map.put(box, atom, value), faults}
        :error -> {box, faults ++ [{path ++ [key], :unknown_key}]}
      end
    end)
  end
end
