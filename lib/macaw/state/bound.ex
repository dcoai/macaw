defmodule Macaw.State.Bound do
  @moduledoc false
  # Bound values resolved (spec/03 §1.4), one way for `Macaw.State.new/2`, fetching and
  # rendering: a cell's settings at the state's values, a slot's request params at them,
  # judged by the source's declared params, a state-bound slot's one-row delivery, and the
  # `window` a slot reads over a window field of its kind (§1.2).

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
  # request params bind the name, the slots of a cell whose settings bind it where the
  # slot's request reads the setting (its order and budget read its settings: every one,
  # unless its component names those they read, `Macaw.RequestReads`, #441), the slot
  # bound to it, and for `window` every slot whose
  # source has a window field, of any kind; the cells whose settings bind it, the cell of
  # every slot in `fetch`, for `selection` every cell it is handed to (`identities`,
  # spec/03 §1.7), and for each state a control chooses (its `choices`, spec/05 §6.7) the
  # control, whose current choice it is. A name nothing reads has no entry.
  @spec readers([String.t()], %{String.t() => Validated.cell()}, map()) :: %{
          String.t() => map()
        }
  def readers(order, cells, identities) do
    order
    |> Enum.with_index()
    |> Enum.flat_map(fn {cell, i} ->
      built = Map.fetch!(cells, cell)
      settings = Map.values(built.bound)
      handed = if Map.has_key?(identities, cell), do: ["selection"], else: []
      chosen = for %{state: name} <- built.choices || [], do: name

      slots =
        built.slots
        |> Enum.sort()
        |> Enum.with_index()
        |> Enum.flat_map(fn {{slot, binding}, j} ->
          requested =
            for {param, name} <- built.bound,
                Macaw.RequestReads.reads?(built.module, slot, param),
                do: name

          names = Map.values(binding.bound) ++ requested ++ slot_reads(binding)

          for name <- names,
              entry <- [{:fetch, {{i, j}, {cell, slot}}}, {:render, {i, cell}}],
              do: {name, entry}
        end)

      # A preference reaches every cell in its context (§1.7.3), so it renders every cell.
      prefs = Macaw.State.Preferences.names()

      for(name <- settings ++ handed ++ chosen ++ prefs, do: {name, {:render, {i, cell}}}) ++
        slots
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {name, entries} ->
      {fetch, render} = Enum.split_with(entries, &(elem(&1, 0) == :fetch))
      {name, %{fetch: placed(fetch), render: placed(render)}}
    end)
  end

  # What a slot reads besides its params and its cell's settings: the state it is bound to,
  # or `window` when its source has a window field. Every kind is a reader: a change from a
  # time window to a numeric one makes a time slot's request lose its window, and which
  # kind the window held before is the previous value's, which no state keeps.
  defp slot_reads(%{source: {:state, name}}), do: [name]

  defp slot_reads(binding),
    do: if(Schema.window_kind(binding.description.schema), do: ["window"], else: [])

  defp placed(entries), do: entries |> Enum.map(&elem(&1, 1)) |> Enum.sort() |> Enum.dedup()

  @doc false
  # A slot bound to a state source, delivered from it: one row, `%{name => value}`, and no
  # rows while the value is `nil` (spec/03 §1.4); a `multi` state's values one row each,
  # in its order (§1.7).
  @spec delivery(String.t(), map()) :: Delivery.t()
  def delivery(name, values) do
    rows =
      case Map.get(values, name) do
        nil -> []
        many when is_list(many) -> Enum.map(many, &%{name => &1})
        value -> [%{name => value}]
      end

    {:ok, delivery} = Delivery.new(rows)
    delivery
  end

  @doc false
  # The `window`, `box` and `as_of` a slot's request carries (spec/03 §1.2, spec/06 §3.5):
  # the window reaches a slot whose source's window field is of its kind, a time window a
  # `:time` field, a numeric range a `:number` field, both as the request's `[from, to]`,
  # and a box a `:point` field as the request's `box`; any other slot reads none. `last` is
  # resolved against the surface's now; `as_of` goes with the window, only for a source
  # that supports it.
  @spec window(Macaw.Data.Source.Description.t(), map(), DateTime.t()) ::
          %{window: list() | nil, box: map() | nil, as_of: DateTime.t() | nil}
  def window(description, values, now) do
    schema = description.schema
    window = Map.get(values, "window")

    field_type =
      case Schema.window_field(schema) do
        nil -> nil
        field -> schema.fields[field].type
      end

    case {field_type, kind(window)} do
      {type, type} when type != nil -> asked(window, now, as_of(window, description))
      _other -> %{window: nil, box: nil, as_of: nil}
    end
  end

  # The window field type a window reaches.
  defp kind(%{box: _box}), do: :point
  defp kind(%{last: _seconds}), do: :time
  defp kind(%{from: from}) when is_number(from), do: :number
  defp kind(%{from: _time}), do: :time
  defp kind(_none), do: nil

  defp asked(%{box: box}, _now, as_of), do: %{window: nil, box: box, as_of: as_of}
  defp asked(window, now, as_of), do: %{window: range(window, now), box: nil, as_of: as_of}

  defp range(%{from: from, to: to}, _now), do: [from, to]

  defp range(%{last: seconds}, now),
    do: [DateTime.add(now, -round(seconds * 1000), :millisecond), now]

  defp as_of(%{as_of: %DateTime{} = as_of}, description) do
    if :as_of in description.supports, do: as_of, else: nil
  end

  defp as_of(_window, _description), do: nil
end
