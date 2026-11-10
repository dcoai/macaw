defmodule Macaw.State.Bound do
  @moduledoc false
  # Bound values resolved (spec/03 §1.4), one way for `Macaw.State.new/2`, fetching and
  # rendering: a cell's settings at the state's values, a slot's request params at them,
  # judged by the source's declared params, a state-bound slot's one-row delivery, and the
  # `window` a slot with a `:time` window field reads (§1.2).

  alias Macaw.Data.{Delivery, Parameter, Schema}
  alias Macaw.Surface.Validated

  @doc false
  # A cell's settings with each bound parameter at its state's value; a state with no
  # value leaves the parameter at its default.
  @spec settings(Validated.cell(), map()) :: map()
  def settings(cell, values) do
    for {param, name} <- cell.bound,
        (value = Map.get(values, name)) != nil,
        into: cell.settings,
        do: {param, value}
  end

  @doc false
  # A slot's request params with each bound param at its state's value, judged by the
  # source's declared params: `{:ok, params}` or the params' faults, by path from the
  # params. A state with no value leaves the param at its default.
  @spec params(Validated.slot(), map()) :: {:ok, map()} | {:error, [term(), ...]}
  def params(%{bound: bound} = slot, _values) when bound == %{}, do: {:ok, slot.params}

  def params(slot, values) do
    given =
      Enum.reduce(slot.bound, slot.params, fn {param, name}, params ->
        case Map.get(values, name) do
          nil -> Map.delete(params, param)
          value -> Map.put(params, param, value)
        end
      end)

    Parameter.validate(slot.description.params, given)
  end

  @doc false
  # Where a slot's params are, by path from the surface: a shorthand's at its cell's own
  # keys, as validation gives them (spec/06 §3.4).
  @spec params_path(Validated.t(), String.t(), String.t()) :: [term(), ...]
  def params_path(validated, cell, slot) do
    case Map.fetch!(validated.surface.cells, cell).source do
      nil -> [:cells, cell, :slots, slot, :params]
      _shorthand -> [:cells, cell, :params]
    end
  end

  @doc false
  # Each slot whose request params bind a state, in reading order: its params' path from
  # the surface, and what judging them needs (the params, the bound ones, the description).
  @spec bound_params(Validated.t()) :: [{[term(), ...], map()}]
  def bound_params(validated) do
    for cell <- validated.order,
        {slot, binding} <- Enum.sort(Map.fetch!(validated.cells, cell).slots),
        binding.bound != %{},
        do:
          {params_path(validated, cell, slot), Map.take(binding, [:params, :bound, :description])}
  end

  @doc false
  # Every bound request param judged at the values, every fault at once by path from the
  # surface; only the slots binding one of `names` are judged.
  @spec param_faults([{[term(), ...], map()}], map(), [String.t()]) :: [term()]
  def param_faults(bound, values, names) do
    for {at, binding} <- bound,
        Enum.any?(binding.bound, fn {_param, name} -> name in names end),
        {:error, faults} <- [params(binding, values)],
        {path, reason} <- faults,
        do: {at ++ path, reason}
  end

  @doc false
  # Where each state is read, cell by cell in reading order (spec/03 §1.5): the states its
  # settings are bound to, and each slot's, in name order: the states its request params
  # are bound to, the state it is bound to, and whether its source has a `:time` window
  # field, which reads `window`.
  @spec reads(Validated.t()) :: [map()]
  def reads(validated) do
    for cell <- validated.order do
      built = Map.fetch!(validated.cells, cell)

      slots =
        for {slot, binding} <- Enum.sort(built.slots) do
          {state, windowed} =
            case binding.source do
              {:state, name} -> {name, false}
              _source -> {nil, time_window?(binding.description)}
            end

          %{slot: slot, params: Map.values(binding.bound), state: state, windowed: windowed}
        end

      %{cell: cell, settings: Map.values(built.bound), slots: slots}
    end
  end

  defp time_window?(description) do
    case Schema.window_field(description.schema) do
      nil -> false
      field -> description.schema.fields[field].type == :time
    end
  end

  @doc false
  # A slot bound to a state source, delivered from it: one row, `%{name => value}`, and no
  # rows while the value is `nil` (spec/03 §1.4).
  @spec delivery(String.t(), map()) :: Delivery.t()
  def delivery(name, values) do
    rows = if (value = Map.get(values, name)) == nil, do: [], else: [%{name => value}]
    {:ok, delivery} = Delivery.new(rows)
    delivery
  end

  @doc false
  # The `window` and `as_of` a slot's request carries (spec/03 §1.2): only a source whose
  # schema has a `:time` window field reads the window; `last` is resolved against the
  # surface's now; `as_of` only for a source that supports it.
  @spec window(Macaw.Data.Source.Description.t(), map(), DateTime.t()) ::
          {[DateTime.t()] | nil, DateTime.t() | nil}
  def window(description, values, now) do
    schema = description.schema

    case {Schema.window_field(schema), Map.get(values, "window")} do
      {nil, _window} ->
        {nil, nil}

      {_field, nil} ->
        {nil, nil}

      {field, window} ->
        if schema.fields[field].type == :time,
          do: {range(window, now), as_of(window, description)},
          else: {nil, nil}
    end
  end

  defp range(%{from: from, to: to}, _now), do: [from, to]

  defp range(%{last: seconds}, now),
    do: [DateTime.add(now, -round(seconds * 1000), :millisecond), now]

  defp range(_as_of_only, _now), do: nil

  defp as_of(%{as_of: %DateTime{} = as_of}, description) do
    if :as_of in description.supports, do: as_of, else: nil
  end

  defp as_of(_window, _description), do: nil
end
