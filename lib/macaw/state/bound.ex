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
  # Each state's readers, by its name, built once at validation (spec/03 §1.5), so what a
  # change makes stale is read from the changed names' entries and never from a walk of
  # every reader. A name's entry is `%{fetch: [{at, {cell, slot}}], render: [{at, cell}]}`,
  # each list in reading order and once each, `at` a reader's place in it: the slots whose
  # request params bind the name, the slots of a cell whose settings bind it (its order and
  # budget read its settings), the slot bound to it, and for `window` every slot whose
  # source has a `:time` window field; the cells whose settings bind it, and the cell of
  # every slot in `fetch`. A name nothing reads has no entry.
  @spec readers([String.t()], %{String.t() => Validated.cell()}) :: %{String.t() => map()}
  def readers(order, cells) do
    order
    |> Enum.with_index()
    |> Enum.flat_map(fn {cell, i} ->
      built = Map.fetch!(cells, cell)
      settings = Map.values(built.bound)

      slots =
        built.slots
        |> Enum.sort()
        |> Enum.with_index()
        |> Enum.flat_map(fn {{slot, binding}, j} ->
          names = Map.values(binding.bound) ++ settings ++ slot_reads(binding)

          for name <- names,
              entry <- [{:fetch, {{i, j}, {cell, slot}}}, {:render, {i, cell}}],
              do: {name, entry}
        end)

      for(name <- settings, do: {name, {:render, {i, cell}}}) ++ slots
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {name, entries} ->
      {fetch, render} = Enum.split_with(entries, &(elem(&1, 0) == :fetch))
      {name, %{fetch: placed(fetch), render: placed(render)}}
    end)
  end

  # What a slot reads besides its params and its cell's settings: the state it is bound to,
  # or `window` when its source has a `:time` window field.
  defp slot_reads(%{source: {:state, name}}), do: [name]

  defp slot_reads(binding),
    do: if(time_window?(binding.description), do: ["window"], else: [])

  defp placed(entries), do: entries |> Enum.map(&elem(&1, 1)) |> Enum.sort() |> Enum.dedup()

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
