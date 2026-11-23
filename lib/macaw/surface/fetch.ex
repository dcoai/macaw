defmodule Macaw.Surface.Fetch do
  @moduledoc false
  # Fetching a validated surface's slots (spec/06 §3.5), defined over its readers
  # (`Macaw.Surface.Readers`): each source reader's request pooled within the surface by
  # source and request, at the largest budget, each fetch bounded in a process of its own,
  # packed into its table, finished, reduced to each reader, and drawn by the readers' one
  # rule. A state reader is delivered from the state, never fetched. With a `manager:`
  # (`Macaw.Surface.Reader`, #443), each pool's window is read through it instead.

  alias Macaw.Component.Drawn
  alias Macaw.Data.{Bounded, Delivery, Source}
  alias Macaw.Data.Source.Finish
  alias Macaw.State.Bound
  alias Macaw.Surface.{Judged, Readers, Sources, Validated}

  @doc false
  @spec fetch(Validated.t(), keyword()) :: %{String.t() => %{deliveries: map(), drawn: Drawn.t()}}
  def fetch(%Validated{} = validated, env) when is_list(env) do
    judged(validated, Judged.judge(validated, env, [:readers]))
  end

  @doc false
  # Fetching from an env judged already (`render/2`'s, #412): its readers, and the state
  # it resolved once.
  @spec judged(Validated.t(), Judged.t()) ::
          %{String.t() => %{deliveries: map(), drawn: Drawn.t()}}
  def judged(validated, judged) do
    # Leaving out `now:` or `ceiling:` is a wrong call (spec/00 §4.3).
    Keyword.fetch!(judged.env, :now)
    Keyword.fetch!(judged.env, :ceiling)

    case Readers.judged(validated, judged) do
      {:ok, readers} -> slots(validated, judged.env, readers, judged.state)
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

  defp slots(validated, env, readers, state) do
    values = state.values
    sources = Keyword.get(env, :sources)
    # Only the timeout reaches each fetch's process, not the env and its link builder.
    timeout = Keyword.fetch!(env, :timeout)

    groups = readers |> Enum.filter(&fetched?/1) |> Enum.group_by(&key/1)
    changes = changes(state)
    outcomes = outcomes(validated, groups, sources, timeout, Keyword.get(env, :manager), changes)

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

  # Each pool's outcome by its key. Without a manager, each pool is fetched from its
  # source, the fetches concurrently, each bounded in a process of its own. With one
  # (`Macaw.Surface.Reader`), each pool's window is read through it once, in this process:
  # a manager's reader reads what its manager has published, so nothing is copied back
  # from another process and its own bound is the reader's.
  defp outcomes(validated, groups, sources, timeout, nil, changes) do
    groups
    |> Task.async_stream(
      fn {key, group} ->
        {key, fetch_group(validated, sources, key, group, timeout, changes)}
      end,
      timeout: :infinity,
      ordered: true
    )
    |> Map.new(fn {:ok, pair} -> pair end)
  end

  defp outcomes(validated, groups, sources, _timeout, {module, arg}, changes) do
    Map.new(groups, fn {{name, request} = key, group} ->
      change = Map.get(changes, name)
      request = asked(%{request | budget: Finish.pooled(Enum.map(group, &budget/1))}, change)

      outcome =
        case Sources.entry(sources, name) do
          {:ok, _struct, _context} ->
            case module.window(arg, name, request) do
              :loading -> :loading
              answer -> outcome(answer, description(validated, hd(group)), request, change)
            end

          # A source gone since the readers were read, as without a manager.
          _gone ->
            {:invalid, [{[:sources, name], :unknown_source}]}
        end

      {key, outcome}
    end)
  end

  defp fetched?(%{reader: {kind, _name, _request}}) when kind in [:source, :derived], do: true
  defp fetched?(_reader), do: false

  # Readers of one source pool when they ask for the same request but for the budget:
  # the same params (bound values resolved), the same order and the same window, since a
  # delivery's first rows are first in one order only.
  defp key(%{reader: {_kind, name, request}}), do: {name, %{request | budget: nil}}

  defp fetch_group(validated, sources, {name, request}, group, timeout, changes) do
    change = Map.get(changes, name)
    request = asked(%{request | budget: Finish.pooled(Enum.map(group, &budget/1))}, change)

    case Sources.entry(sources, name) do
      {:ok, struct, _context} ->
        fetched(struct, description(validated, hd(group)), request, timeout, change)

      # A source gone since the readers were read: its cells are invalid.
      _gone ->
        {:invalid, [{[:sources, name], :unknown_source}]}
    end
  end

  defp budget(%{reader: {_kind, _name, request}}), do: request.budget

  defp description(validated, %{cell: cell, slot: slot}),
    do: Map.fetch!(Map.fetch!(validated.cells, cell).slots, slot).description

  # A fetch's outcome: the delivery finished against the description, or the status of a
  # source that failed, crashed or hung. A delivery that doesn't pack, or that finishing
  # refuses, is `invalid`.
  defp fetched(struct, description, request, timeout, change) do
    case Bounded.run(fn -> Source.fetch(struct, description, request) end, timeout: timeout) do
      {:ok, answer, _spent} -> outcome(answer, description, request, change)
      {:down, reason} -> {:down, reason}
      :hung -> :loading
    end
  end

  # A source's answer, or a reader's window, as its pool's outcome: a delivery packed and
  # finished, any other answer `down`.
  defp outcome({:ok, %Delivery{} = delivery}, description, request, change) do
    with {:ok, packed} <- pack(delivery),
         {:ok, packed, description} <- overlaid(packed, description, request, change),
         {:ok, finished} <- Finish.finish(packed, description, request) do
      {:ok, finished}
    else
      {:error, faults} -> {:invalid, faults}
    end
  end

  defp outcome(error, _description, _request, _change), do: {:down, error}

  # The visitor's overlays by source (spec/13 §3.4), each `{overlay, filters}`, of the
  # sources the visitor has changed: a source changed in no way is fetched as it always is.
  defp changes(state) do
    for {source, overlay} <- state.overlays,
        not Macaw.Overlay.empty?(overlay),
        into: %{},
        do: {source, {overlay, Map.fetch!(state.policies, source).filters}}
  end

  # The request a changed source is asked: as many more rows as the visitor removed, so a
  # budget the source cuts to still holds as many rows once they are retracted.
  defp asked(request, nil), do: request

  defp asked(%{budget: budget} = request, {overlay, _filters}) when is_integer(budget),
    do: %{request | budget: budget + map_size(overlay.removed)}

  defp asked(request, _change), do: request

  # A changed source's delivery with its overlay applied (spec/13 §3.4), packed: the
  # removed rows retracted from the source's table and the added ones the params select
  # appended; it is finished as one whose source honors nothing but its params, so the
  # window, the order and the budget are applied to the rows the visitor sees, theirs and
  # the source's alike. An overlay its table can't take is the delivery's fault.
  defp overlaid(delivery, description, _request, nil), do: {:ok, delivery, description}

  defp overlaid(%Delivery{rows: %Macaw.Data.Table{} = table} = delivery, description, request, {
         overlay,
         filters
       }) do
    case Macaw.Overlay.read(overlay, table, filters, request.params) do
      {:ok, table} ->
        {:ok, %{delivery | rows: table, served: %{delivery.served | ordered: nil}},
         %{description | supports: []}}

      {:error, faults} ->
        {:error, faults}
    end
  end

  defp overlaid(_unpacked, _description, _request, _change),
    do: {:error, [{[:overlay], {:type, :table}}]}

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
