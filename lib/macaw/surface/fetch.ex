defmodule Macaw.Surface.Fetch do
  @moduledoc false
  # Fetching a validated surface's slots (spec/06 §3.5), defined over its readers
  # (`Macaw.Surface.Readers`): each source reader's request pooled within the surface by
  # source and request, at the largest budget, each fetch bounded in a process of its own,
  # packed into its table, finished, reduced to each reader, and drawn by the readers' one
  # rule. A state reader is delivered from the state, never fetched.

  alias Macaw.Component.Drawn
  alias Macaw.Data.{Bounded, Delivery, Source}
  alias Macaw.Data.Source.Finish
  alias Macaw.State.Bound
  alias Macaw.Surface.{Readers, Sources, Validated}

  @defaults [viewer: nil, width: 1200, row_height: 64, timeout: 5_000]

  @doc false
  @spec fetch(Validated.t(), keyword()) :: %{String.t() => %{deliveries: map(), drawn: Drawn.t()}}
  def fetch(%Validated{} = validated, env) when is_list(env) do
    env = Keyword.merge(@defaults, env)
    # Leaving out `now:` or `ceiling:` is a wrong call (spec/00 §4.3).
    Keyword.fetch!(env, :now)
    Keyword.fetch!(env, :ceiling)

    with {:ok, readers} <- Readers.readers(validated, env),
         {:ok, state} <- Macaw.State.resolve(validated, Keyword.get(env, :state)) do
      slots(validated, env, readers, state.values)
    else
      {:error, _faults} -> refused(validated)
    end
  end

  # An env whose values can't fetch: every slot's cell is invalid, with nothing fetched.
  defp refused(validated) do
    Map.new(validated.order, fn name ->
      slots = Map.fetch!(validated.cells, name).slots
      {name, %{deliveries: %{}, drawn: Drawn.pick(Enum.map(slots, fn _slot -> :invalid end))}}
    end)
  end

  defp slots(validated, env, readers, values) do
    sources = Keyword.get(env, :sources)

    outcomes =
      readers
      |> Enum.filter(&fetched?/1)
      |> Enum.group_by(&key/1)
      |> Task.async_stream(
        fn {key, group} -> {key, fetch_group(validated, sources, key, group, env)} end,
        timeout: :infinity,
        ordered: true
      )
      |> Map.new(fn {:ok, pair} -> pair end)

    by_cell = Enum.group_by(readers, & &1.cell)

    Map.new(validated.order, fn cell ->
      {deliveries, states} =
        by_cell
        |> Map.get(cell, [])
        |> Enum.reduce({%{}, []}, fn reader, {deliveries, states} ->
          {status, delivery} = slot_outcome(validated, reader, outcomes, values)
          {:ok, state} = Readers.drawn(status, delivery)

          {if(delivery, do: Map.put(deliveries, reader.slot, delivery), else: deliveries),
           [state | states]}
        end)

      {cell, %{deliveries: deliveries, drawn: Drawn.pick(states)}}
    end)
  end

  defp fetched?(%{reader: {kind, _name, _request}}) when kind in [:source, :derived], do: true
  defp fetched?(_reader), do: false

  # Readers of one source pool when they ask for the same request but for the budget:
  # the same params (bound values resolved), the same order and the same window, since a
  # delivery's first rows are first in one order only.
  defp key(%{reader: {_kind, name, request}}), do: {name, %{request | budget: nil}}

  defp fetch_group(validated, sources, {name, request}, group, env) do
    request = %{request | budget: Finish.pooled(Enum.map(group, &budget/1))}

    case Sources.entry(sources, name) do
      {:ok, struct, _context} -> fetched(struct, description(validated, hd(group)), request, env)
      # A source gone since the readers were read: its cells are invalid.
      _gone -> {:invalid, [{[:sources, name], :unknown_source}]}
    end
  end

  defp budget(%{reader: {_kind, _name, request}}), do: request.budget

  defp description(validated, %{cell: cell, slot: slot}),
    do: Map.fetch!(Map.fetch!(validated.cells, cell).slots, slot).description

  # A fetch's outcome: the delivery finished against the description, or the status of a
  # source that failed, crashed or hung. A delivery that doesn't pack, or that finishing
  # refuses, is `invalid`.
  defp fetched(struct, description, request, env) do
    case Bounded.run(fn -> Source.fetch(struct, description, request) end, timeout: env[:timeout]) do
      {:ok, {:ok, %Delivery{} = delivery}, _spent} ->
        with {:ok, packed} <- pack(delivery),
             {:ok, finished} <- Finish.finish(packed, description, request) do
          {:ok, finished}
        else
          {:error, faults} -> {:invalid, faults}
        end

      {:ok, error, _spent} ->
        {:down, error}

      {:down, reason} ->
        {:down, reason}

      :hung ->
        :loading
    end
  end

  # A slot's status and its delivery, `nil` for none.
  defp slot_outcome(_validated, %{reader: {:invalid, faults}}, _outcomes, _values),
    do: {{:invalid, faults}, nil}

  defp slot_outcome(_validated, %{reader: {:state, name}}, _outcomes, values) do
    case pack(Bound.delivery(name, values)) do
      {:ok, delivery} -> {:live, delivery}
      {:error, faults} -> {{:invalid, faults}, nil}
    end
  end

  defp slot_outcome(validated, reader, outcomes, _values) do
    case Map.fetch!(outcomes, key(reader)) do
      {:ok, delivery} ->
        schema = description(validated, reader).schema

        case Finish.reduce(delivery, schema, budget(reader)) do
          {:ok, reduced} -> {:live, if(reader.clamped, do: runtime(reduced), else: reduced)}
          {:error, faults} -> {{:invalid, faults}, nil}
        end

      status ->
        {status, nil}
    end
  end

  # A delivery packed into its table once, at fetch (#381): finishing, reducing and every
  # reader then read one `%Table{}`, which `Delivery.table/2` answers as it is, so no render
  # packs the rows again. Every delivery is packed here, by this one path (#406), and
  # macaw_data's answer decides: rows it can't read as rows at all are faults at the rows'
  # own path, `[]`, tuple rows or a tensor without `names:` `{[], :unnamed}`
  # (macaw_data#357), and draw the slot `invalid`. Rows whose values don't pack as their
  # types say (faults at a column's values) stay as the source gave them, for finishing to
  # judge and each reader to draw as no data.
  defp pack(%Delivery{} = delivery) do
    case Delivery.table(delivery) do
      {:ok, table} ->
        {:ok, %{delivery | rows: table}}

      {:error, faults} ->
        if Enum.any?(faults, &match?({[], _why}, &1)),
          do: {:error, faults},
          else: {:ok, delivery}
    end
  end

  # A clamped slot's delivery says the runtime brought it within budget.
  defp runtime(%Delivery{served: served} = delivery),
    do: %{delivery | served: %{served | reduced_by: :runtime}}
end
