defmodule Macaw.Page.Pulse do
  @moduledoc """
  A page's ranked pulses (spec/03 §6.3): its surfaces' states and its derived sources'
  engine as one value, run over the page's graph (`Macaw.Page.Graph`). It holds no
  process and reads no clock: `now` is the owner's monotonic milliseconds, as
  `Macaw.Data.Derived.Engine`'s is.

  A change marks its readers: an event applied to a surface (`apply/4`), values an owner
  publishes (`put/4`) and a feed's deliveries (`deliver/4`). The first mark makes a pulse
  due `debounce` milliseconds later (`due/1`), and `run/2` runs it: every marked node in
  rank order, each at most once, an export or a mirror whose value didn't change marking
  nothing, so propagation stops there. The derived sources run in the same pulse through
  the page's one engine (`Macaw.Data.Derived.Engine.run/2`), after the states and exports
  they read, since nothing a derived source answers is read by a state or an export.

  Computing is separate from rendering: a pulse takes no visibility, so a hidden surface's
  mirrors and the derived sources it feeds compute as any others do. What changed is the
  host's to render (`run/2`'s answer, `Macaw.State.affected/2`).
  """

  alias Macaw.Data.{Delivery, Schema}
  alias Macaw.Data.Derived.Engine
  alias Macaw.Layers.Fault
  alias Macaw.Page.Graph

  @enforce_keys [:graph, :states, :types]
  defstruct graph: nil,
            states: %{},
            types: %{},
            values: %{},
            marked: :gb_sets.new(),
            changed: %{},
            due: nil,
            debounce: 250,
            engine: nil,
            inputs: %{},
            deliveries: %{},
            pending: {%{}, %{}},
            outputs: %{},
            derived_marked?: false,
            derived: [],
            runs: %{},
            last: [],
            dropped: []

  @type t :: %__MODULE__{}

  @typedoc """
  What a pulse changed: each surface's changed state names, in name order (for
  `Macaw.State.affected/2`), the derived sources whose answers changed, and each value a
  mirror's declaration refused, by path from the page.
  """
  @type changed :: %{
          states: %{String.t() => [String.t()]},
          derived: [String.t()],
          dropped: [Fault.t()]
        }

  @doc """
  The pulse of a validated page (spec/03 §6.3), `states` each surface's `%Macaw.State{}`
  by its name, built with `Macaw.State.new/2`: `{:ok, pulse}` or `{:error, faults}`. A
  new pulse has run once at `now`, as a page runs at mount: each mirror holds its
  export's value, and each derived source has run over what it reads. `opts`:
  `debounce:`, milliseconds from the first mark to the pulse, `250`; `now:`, the owner's
  monotonic milliseconds, `0`.

  Its faults, every one at once: `states` that aren't a map, `{[:states], {:type,
  :map}}`; a surface of the page with no state, `{[:states, surface], :required}`; a value
  that isn't a state of that surface, `{[:states, surface], {:type, :state}}`; a surface
  the page doesn't hold, `{[:states, surface], {:unknown_surface, surface}}`; opts that
  aren't a keyword list, `{[], {:type, :keyword}}`, an unknown one `{[key], :unknown_key}`,
  a `debounce:` that isn't a non-negative integer `{[:debounce], {:type,
  :non_neg_integer}}` and a `now:` that isn't an integer `{[:now], {:type, :integer}}`.
  """
  @spec new(Macaw.Page.Validated.t(), term(), keyword()) ::
          {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(%Macaw.Page.Validated{graph: %Graph{} = graph} = validated, states, opts \\ []) do
    # Every surface the page holds, panes among them: a hidden pane computes (spec/05 §5.2).
    surfaces = for %{surface: name, validated: v} <- validated.surfaces, into: %{}, do: {name, v}

    case Fault.sort(state_faults(states, surfaces) ++ opt_faults(opts)) do
      [] ->
        types =
          for {name, v} <- surfaces,
              {state, source} <- v.state,
              into: %{},
              do: {{name, state}, source.type}

        exports = for {:export, _, _} = node <- graph.order, do: node
        derived = for {:derived, name} <- graph.order, do: name
        now = Keyword.get(opts, :now, 0)

        pulse = %__MODULE__{
          graph: graph,
          states: states,
          types: types,
          debounce: Keyword.get(opts, :debounce, 250),
          engine: graph.engine,
          inputs: inputs(graph, types, exports),
          outputs: outputs(%{}, graph.engine, derived),
          derived: derived,
          derived_marked?: graph.engine != nil
        }

        {pulse, _changed} =
          exports |> Enum.reduce(pulse, &mark(&2, &1, now)) |> Map.put(:due, now) |> run(now)

        {:ok, pulse}

      faults ->
        {:error, faults}
    end
  end

  # Each export some derived source reads, by its node, built once: the key the engine
  # reads it by and its one-field schema, of the type of the state it names. An export no
  # derived source reads is left out, so a pulse asks only whether its node is held.
  defp inputs(%Graph{engine: nil}, _types, _exports), do: %{}

  defp inputs(graph, types, exports) do
    for {:export, surface, name} = node <- exports,
        Enum.any?(Graph.readers(graph, node), &match?({:input, _}, &1.via)),
        into: %{} do
      [%{from: {:state, ^surface, path}, via: :export}] = Map.fetch!(graph.inputs, node)
      {:ok, schema} = Schema.new(%{name => %{type: Map.fetch!(types, {surface, path})}})
      {node, {surface <> "." <> name, schema}}
    end
  end

  defp state_faults(states, surfaces) when is_map(states) and not is_struct(states) do
    missing =
      for {name, _v} <- surfaces, not Map.has_key?(states, name), do: {[:states, name], :required}

    given =
      for {name, state} <- states do
        cond do
          not Map.has_key?(surfaces, name) -> {[:states, name], {:unknown_surface, name}}
          not match?(%Macaw.State{surface: ^name}, state) -> {[:states, name], {:type, :state}}
          true -> nil
        end
      end

    missing ++ Enum.reject(given, &is_nil/1)
  end

  defp state_faults(_other, _surfaces), do: [{[:states], {:type, :map}}]

  defp opt_faults(opts) do
    if is_list(opts) and Keyword.keyword?(opts) do
      for {key, value} <- opts,
          fault <- opt(key, value),
          do: fault
    else
      [{[], {:type, :keyword}}]
    end
  end

  defp opt(:debounce, ms) when is_integer(ms) and ms >= 0, do: []
  defp opt(:debounce, _other), do: [{[:debounce], {:type, :non_neg_integer}}]
  defp opt(:now, ms) when is_integer(ms), do: []
  defp opt(:now, _other), do: [{[:now], {:type, :integer}}]
  defp opt(key, _value), do: [{[key], :unknown_key}]

  # -- changes -----------------------------------------------------------------------------

  @doc """
  An event applied to one surface's state with `Macaw.State.apply/2` at `now` (spec/03
  §6.3): `{:ok, pulse, changed}`, `changed` the names whose values changed, each marked,
  or the event's faults with nothing changed. A changed `:page` state other surfaces
  share is put into each of them (spec/03 §2.1), found through the graph's index
  (`Macaw.Page.Graph.sharing/2`), judged by each one's declaration, each change marked and
  each value refused in the next run's `dropped`. A surface the page doesn't hold is
  `{[:surface], {:unknown_surface, surface}}`.
  """
  @spec apply(t(), String.t(), Macaw.Data.Event.t(), integer()) ::
          {:ok, t(), [String.t()]} | {:error, [Fault.t(), ...]}
  def apply(%__MODULE__{} = pulse, surface, event, now) do
    with {:ok, state} <- surface_state(pulse, surface),
         {:ok, state, changed} <- Macaw.State.apply(state, event) do
      pulse = changed_states(pulse, surface, state, changed, now)
      {:ok, shared(pulse, surface, state, changed, now), changed}
    end
  end

  # A changed `:page` state the graph says other surfaces share (spec/03 §2.1): its value
  # put into each of theirs with `Macaw.State.put/2`, judged by each one's declaration,
  # each change marked and each refusal kept for the next run's `dropped`. The others are
  # read from the graph's index, so the cost is theirs, never a walk of the page.
  defp shared(pulse, surface, state, changed, now) do
    values = Macaw.State.values(state)

    for(
      name <- changed,
      {:state, other, ^name} <- Graph.sharing(pulse.graph, {:state, surface, name}),
      do: {other, name}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.reduce(pulse, fn {other, names}, pulse ->
      {:ok, state, changed, dropped} =
        Macaw.State.put(Map.fetch!(pulse.states, other), Map.take(values, names))

      pulse = changed_states(pulse, other, state, changed, now)
      %{pulse | dropped: pulse.dropped ++ for({p, r} <- dropped, do: {[:states, other | p], r})}
    end)
  end

  @doc """
  Values an owner publishes put into one surface's state with `Macaw.State.put/2` at `now`
  (spec/03 §6.3, macaw_live 04 §1): `{:ok, pulse, changed, dropped}`, each changed name
  marked, as an event's are. A surface the page doesn't hold is `{:error, [{[:surface],
  {:unknown_surface, surface}}]}`.
  """
  @spec put(t(), String.t(), term(), integer()) ::
          {:ok, t(), [String.t()], [Fault.t()]} | {:error, [Fault.t(), ...]}
  def put(%__MODULE__{} = pulse, surface, values, now) do
    with {:ok, state} <- surface_state(pulse, surface) do
      {:ok, state, changed, dropped} = Macaw.State.put(state, values)
      {:ok, changed_states(pulse, surface, state, changed, now), changed, dropped}
    end
  end

  defp surface_state(pulse, surface) do
    case Map.fetch(pulse.states, surface) do
      {:ok, state} -> {:ok, state}
      :error -> {:error, [{[:surface], {:unknown_surface, surface}}]}
    end
  end

  defp changed_states(pulse, surface, state, changed, now) do
    pulse = %{pulse | states: Map.put(pulse.states, surface, state)}

    Enum.reduce(changed, pulse, fn name, pulse ->
      pulse |> note(surface, name) |> mark({:state, surface, name}, now)
    end)
  end

  @doc """
  A feed's latest deliveries and schemas, each by its name, shown to the page's derived
  sources at `now` (spec/03 §6.3): every derived source reading a feed whose delivery is
  new is marked, as `Macaw.Data.Derived.Engine.push/4` marks it. A page with no derived
  sources answers the pulse as it is.
  """
  @spec deliver(t(), map(), map(), integer()) :: t()
  def deliver(%__MODULE__{engine: nil} = pulse, _deliveries, _schemas, _now), do: pulse

  def deliver(%__MODULE__{pending: {held, held_schemas}} = pulse, deliveries, schemas, now) do
    %{
      pulse
      | deliveries: Map.merge(pulse.deliveries, deliveries),
        pending: {Map.merge(held, deliveries), Map.merge(held_schemas, schemas)},
        derived_marked?: true,
        due: pulse.due || now + pulse.debounce
    }
  end

  @doc "The monotonic millisecond the next pulse is due, or `nil` (spec/03 §6.3)."
  @spec due(t()) :: integer() | nil
  def due(%__MODULE__{due: due}), do: due

  defp mark(pulse, node, now) do
    rank = Map.get(pulse.graph.ranks, node, 0)

    %{
      pulse
      | marked: :gb_sets.add_element({rank, node}, pulse.marked),
        due: pulse.due || now + pulse.debounce
    }
  end

  defp note(pulse, surface, name),
    do: %{pulse | changed: Map.update(pulse.changed, surface, [name], &[name | &1])}

  # -- the pulse ---------------------------------------------------------------------------

  @doc """
  The due pulse run at `now` (spec/03 §6.3): `{pulse, changed}`. Every marked node runs in
  rank order, at most once: a state marks the exports naming it; an export reads its
  state and, when the value changed, marks the mirrors and gives the derived sources
  reading it; a mirror takes its export's value with `Macaw.State.put/2` and, when it
  changed, marks its own readers. An unchanged value marks nothing. Then the page's engine
  runs its marked derived sources in its own rank order. A pulse not yet due answers the
  pulse as it is, and nothing changed.
  """
  @spec run(t(), integer()) :: {t(), changed()}
  def run(%__MODULE__{due: due} = pulse, now) when is_integer(due) and now >= due do
    {pulse, ran, dropped} = drain(%{pulse | last: []}, [], [])
    {pulse, derived, derived_ran} = derived(pulse, now)

    changed = %{
      states:
        Map.new(pulse.changed, fn {s, names} -> {s, names |> Enum.uniq() |> Enum.sort()} end),
      derived: derived,
      dropped: pulse.dropped ++ Enum.reverse(dropped)
    }

    runs = Enum.reduce(ran, pulse.runs, &Map.update(&2, &1, 1, fn n -> n + 1 end))

    {%{
       pulse
       | due: nil,
         changed: %{},
         dropped: [],
         runs: runs,
         last: Enum.reverse(ran) ++ derived_ran
     }, changed}
  end

  def run(%__MODULE__{} = pulse, _now),
    do: {pulse, %{states: %{}, derived: [], dropped: []}}

  # The marked nodes, least rank first; each one run marks only nodes of a greater rank.
  defp drain(pulse, ran, dropped) do
    if :gb_sets.is_empty(pulse.marked) do
      {pulse, ran, dropped}
    else
      {{_rank, node}, marked} = :gb_sets.take_smallest(pulse.marked)
      {pulse, more} = step(%{pulse | marked: marked}, node)
      drain(pulse, [node | ran], more ++ dropped)
    end
  end

  # A state changed: its exports read it.
  defp step(pulse, {:state, _surface, _name} = node), do: {readers(pulse, node, [:export]), []}

  # An export: its state's value, and when it changed, its readers.
  defp step(pulse, {:export, surface, name} = node) do
    value = export_value(pulse, surface, name)

    if Map.has_key?(pulse.values, node) and Map.fetch!(pulse.values, node) === value do
      {pulse, []}
    else
      pulse = %{pulse | values: Map.put(pulse.values, node, value)}
      pulse = deliver_export(pulse, node, value)
      {readers(pulse, node, [:mirror]), []}
    end
  end

  # A mirror's export reached it through a `:mirror` edge: it takes the value.
  defp step(pulse, {:mirror, node}), do: mirror(pulse, node)

  defp mirror(pulse, {:state, surface, name}) do
    [%{from: export}] =
      for %{via: :mirror} = e <- Map.get(pulse.graph.inputs, {:state, surface, name}, []), do: e

    state = Map.fetch!(pulse.states, surface)

    {:ok, state, changed, dropped} =
      Macaw.State.put(state, %{name => Map.fetch!(pulse.values, export)})

    pulse = %{pulse | states: Map.put(pulse.states, surface, state)}
    pulse = Enum.reduce(changed, pulse, &note(&2, surface, &1))
    pulse = if changed == [], do: pulse, else: readers(pulse, {:state, surface, name}, [:export])
    {pulse, for({path, reason} <- dropped, do: {[:states, surface | path], reason})}
  end

  # Marks each node an edge of `vias` leads to: a state's exports, an export's mirrors.
  # A mirror reached from an export is marked as the mirror's own step.
  defp readers(pulse, node, vias) do
    for %{via: via, to: to} <- Graph.readers(pulse.graph, node), via in vias, reduce: pulse do
      pulse -> mark_step(pulse, via, to)
    end
  end

  defp mark_step(pulse, :mirror, to),
    do: %{
      pulse
      | marked:
          :gb_sets.add_element({Map.fetch!(pulse.graph.ranks, to), {:mirror, to}}, pulse.marked)
    }

  defp mark_step(pulse, _via, to),
    do: %{
      pulse
      | marked: :gb_sets.add_element({Map.fetch!(pulse.graph.ranks, to), to}, pulse.marked)
    }

  defp export_value(pulse, surface, name) do
    state = Map.fetch!(pulse.states, surface)
    Map.get(Macaw.State.values(state), exported(pulse, surface, name))
  end

  # The state an export names: the one edge into it.
  defp exported(pulse, surface, name) do
    [%{from: {:state, ^surface, path}, via: :export}] =
      Map.fetch!(pulse.graph.inputs, {:export, surface, name})

    path
  end

  # An export a derived source reads is a delivery of one row, `%{export => value}`, under
  # the schema `new/3` built for it, held for the engine's next push.
  defp deliver_export(pulse, node, value) do
    case Map.fetch(pulse.inputs, node) do
      {:ok, {key, schema}} ->
        {:export, _surface, name} = node
        rows = if value == nil, do: [], else: [%{name => value}]
        {:ok, delivery} = Delivery.new(rows)
        {held, held_schemas} = pulse.pending

        %{
          pulse
          | deliveries: Map.put(pulse.deliveries, key, delivery),
            pending: {Map.put(held, key, delivery), Map.put(held_schemas, key, schema)},
            derived_marked?: true
        }

      :error ->
        pulse
    end
  end

  # The engine's pulse, when anything it reads changed: its own ranked run, each derived
  # source once, an unchanged answer marking nothing (macaw_data spec/02 §8.2). The engine
  # is shown only the deliveries held since the last pulse, keeping the rest as last shown,
  # and answers what ran and what changed, so the pulse costs what it ran. Each changed
  # source's `Output` is cached for `sources/2`.
  defp derived(%{derived_marked?: false} = pulse, _now), do: {pulse, [], []}

  defp derived(%{pending: {deliveries, schemas}} = pulse, now) do
    {engine, answer} =
      pulse.engine |> Engine.push(deliveries, schemas, now) |> Engine.pulse(now)

    ran = for [name] <- answer.ran, do: {:derived, name}
    changed = for [name] <- answer.changed, do: name
    runs = Enum.reduce(ran, pulse.runs, &Map.update(&2, &1, 1, fn n -> n + 1 end))

    {%{
       pulse
       | engine: engine,
         pending: {%{}, %{}},
         outputs: outputs(pulse.outputs, engine, changed),
         derived_marked?: false,
         runs: runs
     }, Enum.sort(changed), Enum.sort_by(ran, &{Map.fetch!(pulse.graph.ranks, &1), &1})}
  end

  # Each named derived source's `Output` over its last good answer, as `sources/2` serves
  # it, put into the cache.
  defp outputs(outputs, nil, _names), do: outputs

  defp outputs(outputs, engine, names) do
    Enum.reduce(names, outputs, fn name, outputs ->
      {:ok, output} = Engine.source(engine, [name])
      Map.put(outputs, name, {output, nil})
    end)
  end

  # -- reading it --------------------------------------------------------------------------

  @doc "Each surface's state by its name, as the pulses left it."
  @spec states(t()) :: %{String.t() => Macaw.State.t()}
  def states(%__MODULE__{states: states}), do: states

  @doc """
  The host's sources with each of the page's derived sources' current answer beside them,
  as a surface renders and fetches them (spec/03 §6.1).
  """
  @spec sources(t(), map()) :: map()
  def sources(%__MODULE__{outputs: outputs}, sources), do: Map.merge(sources, outputs)

  @doc """
  The nodes the last pulse ran, in the order it ran them: the states and exports by rank,
  then the derived sources by theirs (spec/03 §6.3).
  """
  @spec last(t()) :: [Graph.node_id()]
  def last(%__MODULE__{last: last}), do: Enum.map(last, &unmirror/1)

  @doc "How many times each node has run, by node, a node never run left out."
  @spec runs(t()) :: %{Graph.node_id() => pos_integer()}
  def runs(%__MODULE__{runs: runs}), do: Map.new(runs, fn {node, n} -> {unmirror(node), n} end)

  defp unmirror({:mirror, node}), do: node
  defp unmirror(node), do: node

  @doc """
  Why a node or a cell holds what it holds, with values (spec/03 §6.5): `{:ok, edges}` as
  `Macaw.Page.Graph.provenance/2` answers them, each with `value`, the value at its `from`
  now: a state's or an export's value, a derived source's or a feed's last delivery, `nil`
  for none. `:error` for what the graph doesn't hold.
  """
  @spec provenance(t(), Graph.node_id() | Graph.cell()) :: {:ok, [map()]} | :error
  def provenance(%__MODULE__{} = pulse, node) do
    with {:ok, edges} <- Graph.provenance(pulse.graph, node) do
      {:ok, Enum.map(edges, &Map.put(&1, :value, value(pulse, &1.from)))}
    end
  end

  defp value(pulse, {:state, surface, name}),
    do: Map.get(Macaw.State.values(Map.fetch!(pulse.states, surface)), name)

  defp value(pulse, {:export, _, _} = node), do: Map.get(pulse.values, node)
  defp value(pulse, {:feed, name}), do: Map.get(pulse.deliveries, name)

  defp value(pulse, {:derived, name}) do
    case Map.fetch(pulse.outputs, name) do
      {:ok, {output, nil}} -> output.delivery
      :error -> nil
    end
  end
end
