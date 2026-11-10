defmodule Macaw.State.Wire do
  @moduledoc false
  # How a click reaches the host (spec/03 §1.6): the one LiveView event, `"mw-event"`, its
  # params holding the payload macaw_component's `Client.event/3` rendered, read into a
  # `%Macaw.Data.Event{}`. The payload is the viewer's: every fault is a value.

  alias Macaw.Data.Event
  alias Macaw.Surface.Validated

  @limit 8192
  @keys ~w(instance name value identity)

  @doc false
  # Each cell by its instance id, with what an event needs of it: its declared events, the
  # standard states it writes and its actions.
  @spec cells(Validated.t()) :: %{String.t() => map()}
  def cells(%Validated{} = validated) do
    for {name, cell} <- validated.cells, into: %{} do
      writes =
        for {state, _type} <- cell.declarations.writes, state in Macaw.State.standard(), do: state

      {instance(validated, name),
       %{
         cell: name,
         events: cell.declarations.events,
         writes: Enum.sort(writes),
         actions: cell.actions
       }}
    end
  end

  @doc false
  @spec instance(Validated.t(), String.t()) :: String.t()
  def instance(validated, cell), do: "#{validated.surface.name}-#{cell}"

  @doc false
  @spec event(Validated.t(), term(), DateTime.t()) :: {:ok, Event.t()} | {:error, [term(), ...]}
  def event(_validated, %{"mw" => text}, _now) when is_binary(text) and byte_size(text) > @limit,
    do: {:error, [{[:mw], {:limit, :bytes, @limit, byte_size(text)}}]}

  def event(validated, %{"mw" => text}, now) when is_binary(text) do
    case JSON.decode(text) do
      {:ok, %{} = payload} -> payload(validated, payload, now)
      {:ok, _other} -> {:error, [{[:mw], {:type, :map}}]}
      {:error, _reason} -> {:error, [{[:mw], :json}]}
    end
  end

  def event(_validated, %{"mw" => _not_text}, _now), do: {:error, [{[:mw], :json}]}
  def event(_validated, _params, _now), do: {:error, [{[], {:type, :event_params}}]}

  defp payload(validated, payload, now) do
    unknown = for key <- Map.keys(payload), key not in @keys, do: {[key], :unknown_key}
    cells = cells(validated)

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

    {value, times} =
      case {cell, name} do
        {%{}, []} -> times(validated, cell, payload["name"], Map.get(payload, "value"))
        _unknown -> {Map.get(payload, "value"), []}
      end

    case Macaw.Layers.Fault.sort(unknown ++ instance ++ name ++ i ++ times) do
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

  # A value an action of the event sets into a `:time` state, read from ISO 8601.
  defp times(validated, cell, name, value) do
    state = validated.surface.state

    paths =
      for %{on: ^name, set: set, value: {:event, path}} <- cell.actions,
          match?(%{type: :time}, Map.get(state, set)),
          path == :value or match?([:value, _key], path),
          uniq: true,
          do: if(path == :value, do: [], else: tl(path))

    Enum.reduce(paths, {value, []}, fn keys, {value, faults} ->
      case time(value, keys) do
        {:ok, read} -> {put(value, keys, read), faults}
        :error -> {value, faults ++ [{[:value | keys], {:type, :time}}]}
      end
    end)
  end

  defp time(nil, []), do: {:ok, nil}
  defp time(%{} = value, [key]) when not is_map_key(value, key), do: {:ok, nil}
  defp time(%{} = value, [key]), do: time(Map.fetch!(value, key), [])

  defp time(text, []) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, time, _offset} -> {:ok, time}
      {:error, _reason} -> :error
    end
  end

  defp time(_other, _keys), do: :error

  defp put(_value, [], read), do: read
  defp put(%{} = value, [key], read) when is_map_key(value, key), do: Map.put(value, key, read)
  defp put(value, _keys, _read), do: value
end
