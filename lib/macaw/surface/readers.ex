defmodule Macaw.Surface.Readers do
  @moduledoc false
  # A validated surface's readers and their drawn states (spec/06 §3.5): what fetching
  # asks for each slot, and the one rule a slot's drawn state follows. `fetch/2` is defined
  # over these, so a runtime asking them asks exactly what a socketless page fetches.
  #
  # A reader is one slot of one cell. Its bound values are resolved first, at the env's
  # `state:` or the initial values (spec/03 §1.4): params bound to a state take its value,
  # a slot bound to a state is delivered from it, and a slot whose source has a window
  # field of the window's kind carries it (a box as `box`). Its budget is its component's
  # at its cell's declared size, clamped to the ceiling, and its order its component's,
  # resolved through the slot's binding.

  alias Macaw.Component
  alias Macaw.Component.Drawn
  alias Macaw.Data.Delivery
  alias Macaw.Data.Derived.Output
  alias Macaw.Data.Source.{Finish, Order, Request}
  alias Macaw.State.Bound
  alias Macaw.Surface.{Env, Sources, Validated}

  @defaults [viewer: nil, width: 1200, row_height: 64, timeout: 5_000]

  @doc false
  @spec readers(Validated.t(), keyword()) ::
          {:ok, [Macaw.Surface.reader_entry()]} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def readers(%Validated{} = validated, env) when is_list(env) do
    if Keyword.keyword?(env),
      do: judged(validated, env),
      else: {:error, [{[], {:type, :keyword}}]}
  end

  def readers(%Validated{}, _env), do: {:error, [{[], {:type, :keyword}}]}
  def readers(_validated, _env), do: {:error, [{[:validated], {:type, :validated}}]}

  # The env's values judged as fetching judges them, then the state resolved: a value that
  # can't fetch is a fault, never a reader.
  defp judged(validated, env) do
    env = Keyword.merge(@defaults, env)
    required = for key <- [:ceiling, :now], not Keyword.has_key?(env, key), do: {[key], :required}

    with [] <- Enum.sort(required ++ Env.fetch_faults(env)),
         {:ok, state} <- Macaw.State.resolve(validated, Keyword.get(env, :state)) do
      {:ok, entries(validated, env, state.values)}
    else
      {:error, faults} -> {:error, faults}
      faults -> {:error, faults}
    end
  end

  # One reader per bound slot, in reading order: each cell in the surface's order, its
  # slots by name.
  defp entries(validated, env, values) do
    {layout, options} = validated.layout
    sources = Keyword.get(env, :sources)

    # The place is read in the body: a comprehension's `place = …` is a filter, which drops
    # a cell whose place is `nil`, a stack's or a flow's (#232).
    for name <- validated.order,
        cell = Map.fetch!(validated.cells, name),
        {slot, binding} <- Enum.sort(cell.slots) do
      place = Map.fetch!(validated.surface.cells, name).place
      size = layout.size(place, options, env[:width], env[:row_height])
      # The settings bound values resolved: the budget and the order read them (spec/03 §1.4).
      settings = Bound.settings(cell, values)
      path = [:cells, name, :slots, slot]

      budget = budget(cell.module, slot, settings, size, env[:ceiling], path)
      order = order(cell.module, settings, slot, binding, path)

      params =
        case Bound.params(binding, values) do
          {:ok, params} ->
            {:ok, params}

          {:error, faults} ->
            at = Bound.params_path(validated, name, slot)
            {:error, for({p, reason} <- faults, do: {at ++ p, reason})}
        end

      {reader, clamped} =
        case faults([budget, order, params]) do
          [] ->
            {:ok, {rows, clamped}} = budget
            {:ok, order} = order
            {:ok, params} = params
            ask = %{params: params, order: order, budget: rows}
            {reader(binding, ask, sources, values, env, path), clamped}

          faults ->
            {{:invalid, faults}, false}
        end

      %{cell: name, slot: slot, reader: reader, clamped: clamped and match?({_, _, _}, reader)}
    end
  end

  defp faults(answers), do: for({:error, faults} <- answers, fault <- faults, do: fault)

  # The slot's budget at its cell's size, clamped to the ceiling: `{rows, clamped}`.
  defp budget(module, slot, settings, size, ceiling, path) do
    with {:ok, rows} <- Component.budget(module, slot, settings, size),
         {:ok, pair} <- Finish.ceiling(rows, host: ceiling) do
      {:ok, pair}
    else
      {:error, faults} when is_list(faults) -> {:error, faults}
      {:error, reason} -> {:error, [{path ++ [:budget], reason}]}
    end
  end

  # The order a slot's component asks for, in fields (`Component.resolve_order/4`, its
  # role keys resolved through the slot's binding), when the slot's schema can answer it.
  defp order(module, settings, slot, binding, path) do
    with {:ok, order} <- Component.resolve_order(module, slot, settings, binding.fields),
         [] <- Order.faults(order, binding.description.schema) do
      {:ok, order}
    else
      {:error, reason} -> {:error, [{path ++ [:order], reason}]}
      faults -> {:error, for({p, reason} <- faults, do: {path ++ p, reason})}
    end
  end

  # A slot bound to a state source is delivered from it, never fetched; a host source's
  # request is the params, window, order and budget, with the viewer and now. A source gone
  # or malformed since validation, or a request they can't make, is the slot's `invalid`.
  defp reader(%{source: {:state, name}}, _ask, _sources, _values, _env, _path),
    do: {:state, name}

  defp reader(binding, ask, sources, values, env, path) do
    name = binding.source
    asked = Bound.window(binding.description, values, env[:now])

    request =
      Request.new(
        params: ask.params,
        order: ask.order,
        window: asked.window,
        box: asked.box,
        as_of: asked.as_of,
        budget: ask.budget,
        viewer: env[:viewer],
        now: env[:now]
      )

    case {Sources.entry(sources, name), request} do
      {:unknown, _request} -> {:invalid, [{path ++ [:source], {:unknown_source, name}}]}
      {:malformed, _request} -> {:invalid, [{path ++ [:source], {:bad_source, name}}]}
      {{:ok, _source, _context}, {:error, faults}} -> {:invalid, faults}
      {{:ok, %Output{}, _context}, {:ok, request}} -> {:derived, name, request}
      {{:ok, _source, _context}, {:ok, request}} -> {:source, name, request}
    end
  end

  @doc false
  # A slot's drawn state (macaw_component 02 §6) from its reader's status and its
  # delivery, the last one kept or `nil`: every fact goes through the one precedence, so
  # an empty answer is no data whatever else it says, and a stale one says so even when
  # capped. A derived source down with a last good output is `stale`.
  @spec drawn(Macaw.Surface.reader_status(), Delivery.t() | nil) ::
          {:ok, Drawn.t()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def drawn(status, delivery) do
    case {status(status, delivery), delivery} do
      {{:error, faults}, _delivery} -> {:error, faults}
      {_state, delivery} when delivery != nil and not is_struct(delivery, Delivery) -> bad()
      {{:ok, state}, nil} -> {:ok, state}
      {{:ok, state}, delivery} -> {:ok, Drawn.pick([state | facts(delivery)])}
      {{:only, state}, _delivery} -> {:ok, state}
    end
  end

  defp bad, do: {:error, [{[:delivery], {:type, :delivery}}]}

  # The status's own state: `{:ok, state}` to weigh with the delivery's facts, `{:only,
  # state}` whatever the delivery says.
  defp status(:live, nil), do: {:ok, :no_data}
  defp status(:live, _delivery), do: {:ok, :live}
  defp status(:stale, _delivery), do: {:ok, :stale}
  defp status(:loading, _delivery), do: {:only, :loading}
  defp status({:down, {:derived, _id, _kind}}, %Delivery{}), do: {:ok, :stale}
  defp status({:down, _reason}, _delivery), do: {:only, :down}
  defp status({:invalid, faults}, _delivery) when is_list(faults), do: {:only, :invalid}
  defp status(_other, _delivery), do: {:error, [{[:status], :unknown_status}]}

  defp facts(%Delivery{served: served} = delivery) do
    [
      if(Delivery.empty?(delivery), do: :no_data, else: :live),
      if(served.stale, do: :stale, else: :live),
      if(served.capped or served.reduced_by != nil, do: :capped, else: :live)
    ]
  end
end
