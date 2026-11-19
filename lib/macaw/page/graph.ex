defmodule Macaw.Page.Graph do
  @moduledoc """
  A page's DAG (spec/03 §6): every source on the page as a node, every binding as an edge,
  built by pure functions when the page validates (`Macaw.Page.validate/3`) and held in
  `%Macaw.Page.Validated{}`'s `graph`.

  **Nodes:**
    * `{:feed, name}`, a host source a slot or a derived source reads;
    * `{:derived, name}`, one of the page's derived sources (`derived:`, spec/03 §6.1);
    * `{:state, surface, name}`, a state source a surface holds, its mirrors among them;
    * `{:export, surface, name}`, an export (spec/03 §5).

  A **cell**, `{:cell, surface, cell}`, is where bindings end: it reads, and nothing reads
  it.

  **Edges,** `%{from: node, to: node | cell, via: via, crosses: crosses}`, each a binding:
    * `:export`, a state to the export naming it; `:mirror`, an export to a mirror reading it;
    * `{:input, i}`, a derived source's `i`th input;
    * `{:slot, slot}`, a slot bound to a feed, a derived source or a state;
    * `{:request, slot, param}`, a slot's request param bound to a state;
    * `{:param, param}`, a setting bound to a state;
    * `{:window, slot}` and `:selection`, the standard state a slot or a cell reads by its
      schema (spec/03 §1.2, §1.7).

  `crosses` is `nil` for an edge whose two ends one process holds, else `{from, to}`, the
  holders of its two ends (spec/03 §6.4): `:page`, `{:region, name}` for a persistent
  region, `:visit` for `:session` state and `{:shared, surface}` for `:shared` state.

  `order` is every node in rank order, `ranks` each node's rank: a node no node reads into
  is 0, any other one more than its greatest input. `engine` is the page's
  `Macaw.Data.Derived.Engine` over its derived sources, `nil` with none.

  `shared` is each `:page` identity two or more of the page's surfaces declare (spec/03
  §2.1), `{:page, name}`, to those surfaces in name order: one value, held by each
  surface's own node and judged by its own declaration, so a write on one reaches the
  others by this index (`sharing/2`), never by a walk of the page's surfaces.
  """

  alias Macaw.Data.Derived
  alias Macaw.Data.Derived.Engine
  alias Macaw.Layers.Fault

  @enforce_keys [:order, :ranks, :edges, :readers, :inputs, :homes, :engine]
  defstruct [
    :order,
    :ranks,
    :edges,
    :readers,
    :inputs,
    :homes,
    :engine,
    shared: %{},
    crossing: []
  ]

  @type node_id ::
          {:feed, String.t()}
          | {:derived, String.t()}
          | {:state, String.t(), String.t()}
          | {:export, String.t(), String.t()}

  @type cell :: {:cell, String.t(), String.t()}

  @type holder :: :page | :visit | {:region, String.t()} | {:shared, String.t()}

  @type edge :: %{
          from: node_id(),
          to: node_id() | cell(),
          via: term(),
          crosses: nil | {holder(), holder()}
        }

  @type t :: %__MODULE__{
          order: [node_id()],
          ranks: %{node_id() => non_neg_integer()},
          edges: [edge()],
          readers: %{node_id() => [edge()]},
          inputs: %{(node_id() | cell()) => [edge()]},
          homes: %{(node_id() | cell()) => holder() | nil},
          engine: Engine.t() | nil,
          shared: %{{:page, String.t()} => [String.t(), ...]},
          crossing: [edge()]
        }

  # -- the derived sources (spec/03 §6.1) --------------------------------------------------

  @doc false
  # The page's derived sources defined by one engine, before its surfaces validate:
  # `{engine, sources, faults}`, `sources` the host's with each derived source's output
  # beside them, so a slot binds one by name as any source. Each input names a feed, a
  # derived source, or an export as `"<surface>.<export>"`.
  @spec engine(term(), map(), %{String.t() => Macaw.Surface.t()}) ::
          {Engine.t() | nil, map(), [Fault.t()]}
  def engine(derived, sources, _surfaces) when derived == %{}, do: {nil, sources, []}

  def engine(%{} = derived, sources, surfaces) when not is_struct(derived) do
    shape =
      for {name, source} <- Enum.sort(derived),
          reason <- shape(name, source, sources),
          do: {[:derived, name], reason}

    with [] <- shape,
         {:ok, engine} <-
           Engine.new(Map.new(derived, fn {n, d} -> {[n], d} end),
             sources: Map.keys(sources) ++ export_names(surfaces),
             debounce: 0
           ) do
      outputs =
        Map.new(derived, fn {name, _source} ->
          {:ok, output} = Engine.source(engine, [name])
          {name, {output, nil}}
        end)

      {engine, Map.merge(sources, outputs), []}
    else
      {:error, errors} -> {nil, sources, engine_faults(errors, surfaces)}
      shape -> {nil, sources, shape}
    end
  end

  def engine(_other, sources, _surfaces), do: {nil, sources, [{[:derived], {:type, :map}}]}

  defp shape(name, %Derived{}, sources) do
    cond do
      not (is_binary(name) and Regex.match?(~r/\A[a-z][a-z0-9_]*\z/, name)) -> [{:type, :name}]
      Map.has_key?(sources, name) -> [{:duplicate, name}]
      true -> []
    end
  end

  defp shape(_name, _other, _sources), do: [{:type, :derived}]

  # Every export a page surface's document declares, as an engine source's name.
  defp export_names(surfaces) do
    for {name, %Macaw.Surface{} = surface} <- surfaces,
        {all, _faults} = Macaw.Surface.Exports.all(surface.exports, surface.cells),
        {export, _at} <- all,
        do: name <> "." <> export
  end

  # An engine's faults at `[:derived, name | at]`; an input naming a surface's state it
  # doesn't export is a binding to an internal.
  defp engine_faults(errors, surfaces) do
    for {[name], at, reason} <- errors do
      {[:derived, name | at], internal(reason, surfaces)}
    end
  end

  defp internal({:unknown_input, input}, surfaces) do
    with spelled when is_binary(spelled) <- input_name(input),
         [surface, state] <- String.split(spelled, ".", parts: 2),
         {:ok, %Macaw.Surface{} = s} <- Map.fetch(surfaces, surface),
         true <- Map.has_key?(s.state, state) or state in Macaw.State.standard() do
      {:not_exported, surface, state}
    else
      _other -> {:unknown_input, input}
    end
  end

  defp internal(reason, _surfaces), do: reason

  defp input_name({:source, name}), do: name
  defp input_name(name) when is_binary(name), do: name
  defp input_name(_other), do: nil

  # -- the graph (spec/03 §6.2) ------------------------------------------------------------

  @doc false
  # The page's graph of its validated surfaces, `{:ok, graph}`, or `{:error, faults}`: each
  # cycle named in full, at the `from` of the first mirror in it. `persistent` names the
  # persistent regions, read from the stack.
  @spec build(
          [{String.t(), [term(), ...], Macaw.Surface.Validated.t()}],
          term(),
          Engine.t() | nil
        ) ::
          {:ok, t()} | {:error, [Fault.t(), ...]}
  def build(indexed, stack, engine) do
    persistent =
      for {name, region} <- Map.get(stack || %{}, :regions, %{}),
          Map.get(region, :persistent, false) == true,
          into: MapSet.new(),
          do: name

    new(indexed, persistent, engine)
  end

  @doc """
  The graph of a page's validated surfaces (spec/03 §6.2), as `Macaw.Page.validate/3`
  builds it: `indexed` each surface the page holds as `{region, at, validated}`, its
  region and its path from the page (`[:regions, region, i]`, a pane's under its
  container, spec/05 §5.1), `persistent` the names of the persistent regions, and `engine` the page's derived sources' engine, or `nil`.
  Answers `{:ok, graph}`, or `{:error, faults}`: each cycle, `{:cycle, nodes}`, its nodes
  in order from the first and back to it, at the `from` of the first mirror in it.
  """
  @spec new(
          [{String.t(), [term(), ...], Macaw.Surface.Validated.t()}],
          Enumerable.t(),
          Engine.t() | nil
        ) ::
          {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(indexed, persistent, engine) do
    persistent = MapSet.new(persistent)
    places = Map.new(indexed, fn {_region, at, v} -> {v.surface.name, at} end)
    derived = if engine, do: engine.derived |> Map.keys() |> Enum.map(&hd/1), else: []

    surface_homes =
      Map.new(indexed, fn {region, _i, v} ->
        {v.surface.name, if(region in persistent, do: {:region, region}, else: :page)}
      end)

    raw =
      Enum.flat_map(indexed, fn {_region, _i, v} -> surface_edges(v, derived) end) ++
        derived_edges(engine)

    states =
      for {_region, _i, v} <- indexed,
          name <- held(v),
          do: {{:state, v.surface.name, name}, home(v, name, surface_homes)}

    exports =
      for {_region, _i, v} <- indexed,
          {name, _state} <- v.exports,
          do: {{:export, v.surface.name, name}, Map.fetch!(surface_homes, v.surface.name)}

    homes =
      Map.new(
        states ++
          exports ++
          for(
            {_r, _i, v} <- indexed,
            {cell, _} <- v.cells,
            do: {{:cell, v.surface.name, cell}, Map.fetch!(surface_homes, v.surface.name)}
          ) ++
          for(n <- derived, do: {{:derived, n}, :page})
      )

    edges =
      for edge <- raw |> Enum.uniq() |> Enum.sort_by(&{&1.from, &1.to, &1.via}) do
        {from, to} = {Map.get(homes, edge.from), Map.get(homes, edge.to)}
        Map.put(edge, :crosses, if(from == nil or from == to, do: nil, else: {from, to}))
      end

    nodes =
      (Enum.map(states ++ exports, &elem(&1, 0)) ++
         Enum.map(derived, &{:derived, &1}) ++
         for(%{from: {:feed, _} = feed} <- edges, do: feed))
      |> Enum.uniq()

    readers = Enum.group_by(edges, & &1.from)
    inputs = Enum.group_by(edges, & &1.to)

    by_name = Map.new(indexed, fn {_region, _i, v} -> {v.surface.name, v} end)

    standard =
      for %{from: {:export, surface, export}, to: {:derived, name}, via: {:input, i}} <- edges,
          v = Map.get(by_name, surface),
          v != nil and not Map.has_key?(v.state, Map.get(v.exports, export)),
          do: {[:derived, name, :from, i], {:standard_export, surface, export}}

    case Fault.sort(
           standard ++ for(c <- cycles(nodes, readers), do: {at(c, places), {:cycle, c}})
         ) do
      [] ->
        ranks = ranks(nodes, inputs)

        {:ok,
         %__MODULE__{
           order: Enum.sort_by(nodes, &{Map.fetch!(ranks, &1), &1}),
           ranks: ranks,
           edges: edges,
           readers: readers,
           inputs: inputs,
           homes: homes,
           engine: engine,
           shared: shared(indexed),
           crossing: Enum.filter(edges, & &1.crosses)
         }}

      faults ->
        {:error, faults}
    end
  end

  # Each `:page` identity two or more surfaces declare, to those surfaces in name order.
  defp shared(indexed) do
    for(
      {_region, _i, v} <- indexed,
      {name, %{scope: :page}} <- v.state,
      do: {name, v.surface.name}
    )
    |> Enum.group_by(&{:page, elem(&1, 0)}, &elem(&1, 1))
    |> Map.new(fn {identity, surfaces} -> {identity, surfaces |> Enum.uniq() |> Enum.sort()} end)
    |> Map.filter(fn {_identity, surfaces} -> length(surfaces) > 1 end)
  end

  # Every state a surface holds: its declared and per-cell sources, never a `:local` one,
  # and the two standard ones.
  defp held(v) do
    declared = for {name, source} <- v.state, source.scope != :local, do: name
    Enum.uniq(declared ++ Macaw.State.standard())
  end

  # Who holds a state (macaw_live 04 §5): the surface's process for its own and `:region`
  # state, the page for `:page` and `:viewer`, the visit for `:session`, and the owner for
  # `:shared`.
  defp home(v, name, surface_homes) do
    surface = v.surface.name

    case Map.fetch(v.state, name) do
      {:ok, %{scope: scope}} when scope in [:page, :viewer] -> :page
      {:ok, %{scope: :session}} -> :visit
      {:ok, %{scope: :shared}} -> {:shared, surface}
      _surface_or_region -> Map.fetch!(surface_homes, surface)
    end
  end

  defp surface_edges(v, derived) do
    s = v.surface.name
    state = &{:state, s, &1}

    exports = for {name, path} <- v.exports, do: edge(state.(path), {:export, s, name}, :export)

    mirrors =
      for {name, %{from: {:export, from, export}}} <- v.state,
          do: edge({:export, from, export}, state.(name), :mirror)

    cells =
      for {cell, built} <- v.cells, edge <- cell_edges(s, cell, built, derived, v), do: edge

    exports ++ mirrors ++ cells
  end

  defp cell_edges(s, cell, built, derived, v) do
    to = {:cell, s, cell}

    params = for {param, name} <- built.bound, do: edge({:state, s, name}, to, {:param, param})

    slots =
      for {slot, binding} <- built.slots,
          edge <- slot_edges(s, slot, binding, to, derived),
          do: edge

    handed =
      if Map.has_key?(v.identities, cell),
        do: [edge({:state, s, "selection"}, to, :selection)],
        else: []

    params ++ slots ++ handed
  end

  defp slot_edges(s, slot, binding, to, derived) do
    source =
      case binding.source do
        {:state, name} -> {:state, s, name}
        name -> if name in derived, do: {:derived, name}, else: {:feed, name}
      end

    window =
      if not match?({:state, _}, binding.source) and
           Macaw.Data.Schema.window_kind(binding.description.schema),
         do: [edge({:state, s, "window"}, to, {:window, slot})],
         else: []

    requests =
      for {param, name} <- binding.bound, do: edge({:state, s, name}, to, {:request, slot, param})

    [edge(source, to, {:slot, slot}) | window ++ requests]
  end

  # Each derived source's inputs, resolved as its engine resolved them: a derived source,
  # an export (`"<surface>.<export>"`) or a feed.
  defp derived_edges(nil), do: []

  defp derived_edges(engine) do
    for {[name], source} <- engine.derived,
        {{input, _window}, i} <- Enum.with_index(source.from) do
      from =
        case Engine.resolve(engine, [], input) do
          {:derived, [other]} -> {:derived, other}
          {:source, spelled} -> source_node(spelled)
        end

      edge(from, {:derived, name}, {:input, i})
    end
  end

  defp source_node(name) do
    case String.split(name, ".", parts: 2) do
      [surface, export] -> {:export, surface, export}
      [feed] -> {:feed, feed}
    end
  end

  defp edge(from, to, via), do: %{from: from, to: to, via: via}

  # -- acyclicity and ranks ----------------------------------------------------------------

  # Each cycle among the nodes, named from its least node and back to it, found once.
  defp cycles(nodes, readers) do
    next = fn node ->
      for %{to: to} <- Map.get(readers, node, []), not match?({:cell, _, _}, to), do: to
    end

    {_seen, found} =
      Enum.reduce(Enum.sort(nodes), {%{}, []}, fn node, {seen, found} ->
        visit(node, [], next, seen, found)
      end)

    found
    |> Enum.map(&canonical/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # A depth-first walk: `:open` on the path, `:done` once every reader is walked; a reader
  # open on the path closes a cycle.
  defp visit(node, path, next, seen, found) do
    case Map.get(seen, node) do
      :done ->
        {seen, found}

      :open ->
        loop = [node | Enum.reverse(Enum.take_while(path, &(&1 != node)))] ++ [node]
        {seen, [loop | found]}

      nil ->
        seen = Map.put(seen, node, :open)

        {seen, found} =
          Enum.reduce(next.(node), {seen, found}, fn reader, {seen, found} ->
            visit(reader, [node | path], next, seen, found)
          end)

        {Map.put(seen, node, :done), found}
    end
  end

  # A cycle `[a, b, …, a]` started at its least node.
  defp canonical(cycle) do
    members = Enum.drop(cycle, -1)
    {before, from_least} = Enum.split_while(members, &(&1 != Enum.min(members)))
    from_least ++ before ++ [hd(from_least)]
  end

  # Where a cycle is refused: the `from` of its first mirror, by path from the page.
  defp at(cycle, places) do
    cycle
    |> Enum.zip(tl(cycle))
    |> Enum.find_value(fn
      {{:export, _, _}, {:state, surface, name}} ->
        Map.fetch!(places, surface) ++ [:state, name, :from]

      _other ->
        nil
    end)
  end

  defp ranks(nodes, inputs) do
    Enum.reduce(nodes, %{}, &rank_of(&1, inputs, &2))
  end

  defp rank_of(node, inputs, ranks) do
    case Map.fetch(ranks, node) do
      {:ok, _rank} ->
        ranks

      :error ->
        from = for %{from: from} <- Map.get(inputs, node, []), do: from
        ranks = Enum.reduce(from, ranks, &rank_of(&1, inputs, &2))
        rank = from |> Enum.map(&(Map.fetch!(ranks, &1) + 1)) |> Enum.max(fn -> 0 end)
        Map.put(ranks, node, rank)
    end
  end

  # -- reading it --------------------------------------------------------------------------

  @doc """
  The edges out of a node (spec/03 §6.2): its readers, each edge once, `[]` for a node
  nothing reads or the graph doesn't hold.
  """
  @spec readers(t(), node_id()) :: [edge()]
  def readers(%__MODULE__{readers: readers}, node), do: Map.get(readers, node, [])

  @doc """
  Why a node or a cell holds what it holds (spec/03 §6.5): `{:ok, edges}`, every edge on a
  path into it, each once, by the rank of the node it leaves and then as the graph orders
  edges, so the first edges leave the sources everything else is computed from; `:error`
  for what the graph doesn't hold.
  """
  @spec provenance(t(), node_id() | cell()) :: {:ok, [edge()]} | :error
  def provenance(%__MODULE__{} = graph, node) do
    if Map.has_key?(graph.ranks, node) or Map.has_key?(graph.inputs, node) do
      edges = back(graph, [node], MapSet.new(), [])
      {:ok, Enum.sort_by(edges, &{Map.fetch!(graph.ranks, &1.from), &1.from, &1.to, &1.via})}
    else
      :error
    end
  end

  defp back(_graph, [], _seen, acc), do: acc

  defp back(graph, [node | rest], seen, acc) do
    if MapSet.member?(seen, node) do
      back(graph, rest, seen, acc)
    else
      into = Map.get(graph.inputs, node, [])
      back(graph, Enum.map(into, & &1.from) ++ rest, MapSet.put(seen, node), into ++ acc)
    end
  end

  @doc """
  The other surfaces' nodes holding the value a surface's state node holds (spec/03 §2.1,
  §6.2): for a state its surface declares at `:page`, each other surface's state of that
  name declared at `:page`, in surface name order; `[]` for any other node. A write on one
  is put into each of them, read from the graph's `shared` index at a cost independent of
  the page's surfaces.
  """
  @spec sharing(t(), node_id()) :: [node_id()]
  def sharing(%__MODULE__{shared: shared}, {:state, surface, name}) do
    surfaces = Map.get(shared, {:page, name}, [])

    if surface in surfaces,
      do: for(other <- surfaces, other != surface, do: {:state, other, name}),
      else: []
  end

  def sharing(%__MODULE__{}, _node), do: []

  @doc """
  Every edge whose two ends different processes hold (spec/03 §6.4), each with its
  `crosses`, in the graph's order: the bindings a live runtime carries between processes,
  and no other. They are found once, when the graph is built (#417).
  """
  @spec crossing(t()) :: [edge()]
  def crossing(%__MODULE__{crossing: crossing}), do: crossing

  # -- described (spec/06 §1.4) ------------------------------------------------------------

  @typedoc "What a described node is (spec/06 §1.4): a feed is a `:source`."
  @type kind :: :source | :derived | :state | :export | :cell

  @typedoc "A described node: its id, kind, label, surface (or `nil`) and rank."
  @type described_node :: %{
          id: String.t(),
          kind: kind(),
          label: String.t(),
          surface: String.t() | nil,
          rank: non_neg_integer()
        }

  @typedoc "A described edge: its two ends' ids, the binding's kind and its label."
  @type described_edge :: %{
          source: String.t(),
          target: String.t(),
          kind: :export | :mirror | :input | :slot | :request | :param | :window | :selection,
          label: String.t()
        }

  @typedoc "A page's data flow described as plain nodes and edges (spec/06 §1.4)."
  @type described :: %{nodes: [described_node()], edges: [described_edge()]}

  @doc """
  The page's data flow as plain nodes and edges (spec/06 §1.4), for a diagram drawn with
  no dependency on this library: of a graph, or of a `%Macaw.Page.Validated{}` its graph,
  `{:ok, %{nodes, edges}}`, read from the graph's own nodes, ranks and edges.

    * **Nodes,** each `%{id, kind, label, surface, rank}`: every node of the graph and
      every cell a binding ends at, but a standard state (`window`, `selection`) no binding
      reads. `kind` is `:source` (a feed), `:derived`, `:state`, `:export` or `:cell`;
      `id` its kind and name, `"source:<name>"`, `"derived:<name>"`,
      `"state:<surface>.<name>"`, `"export:<surface>.<name>"` or
      `"cell:<surface>.<cell>"`; `label` its name, a surface's own as
      `"<surface>.<name>"`; `surface` its surface's name, `nil` for a source or a derived
      source; `rank` its rank in the graph, a cell's one more than its greatest input's.
      In rank order, then as the graph orders nodes.
    * **Edges,** each `%{source, target, kind, label}`, one per binding, in the graph's
      order: its ends' ids, `kind` the binding's (`:export`, `:mirror`, `:input`, `:slot`,
      `:request`, `:param`, `:window`, `:selection`), and `label` that kind's word and what
      it binds: `"slot rows"`, `"request rows.service"`, `"param sort"`, `"input 0"`,
      `"window rows"`, `"export"`, `"mirror"`, `"selection"`.

  Anything else is `{:error, [{[], {:type, :graph}}]}`.
  """
  @spec describe(term()) :: {:ok, described()} | {:error, [Fault.t(), ...]}
  def describe(%Macaw.Page.Validated{graph: %__MODULE__{} = graph}), do: describe(graph)

  def describe(%__MODULE__{} = graph) do
    standard = Macaw.State.standard()

    held =
      for node <- graph.order,
          not unread_standard?(node, standard, graph.readers),
          do: {Map.fetch!(graph.ranks, node), node}

    cells =
      for {{:cell, _, _} = cell, into} <- graph.inputs,
          do: {1 + Enum.max(for(%{from: from} <- into, do: Map.fetch!(graph.ranks, from))), cell}

    nodes = for {rank, node} <- Enum.sort(held ++ cells), do: described_node(node, rank)

    edges =
      for edge <- graph.edges do
        {kind, label} = described_via(edge.via)
        %{source: id(edge.from), target: id(edge.to), kind: kind, label: label}
      end

    {:ok, %{nodes: nodes, edges: edges}}
  end

  def describe(_other), do: {:error, [{[], {:type, :graph}}]}

  # A standard state no binding reads: every surface holds one, so it is left out.
  defp unread_standard?({:state, _surface, name} = node, standard, readers),
    do: name in standard and not Map.has_key?(readers, node)

  defp unread_standard?(_node, _standard, _readers), do: false

  defp described_node(node, rank) do
    {kind, label, surface} =
      case node do
        {:feed, name} -> {:source, name, nil}
        {:derived, name} -> {:derived, name, nil}
        {kind, surface, name} -> {kind, surface <> "." <> name, surface}
      end

    %{
      id: Atom.to_string(kind) <> ":" <> label,
      kind: kind,
      label: label,
      surface: surface,
      rank: rank
    }
  end

  defp id({:feed, name}), do: "source:" <> name
  defp id({:derived, name}), do: "derived:" <> name
  defp id({kind, surface, name}), do: Atom.to_string(kind) <> ":" <> surface <> "." <> name

  defp described_via(:export), do: {:export, "export"}
  defp described_via(:mirror), do: {:mirror, "mirror"}
  defp described_via(:selection), do: {:selection, "selection"}
  defp described_via({:input, i}), do: {:input, "input #{i}"}
  defp described_via({:slot, slot}), do: {:slot, "slot #{slot}"}
  defp described_via({:request, slot, param}), do: {:request, "request #{slot}.#{param}"}
  defp described_via({:param, param}), do: {:param, "param #{param}"}
  defp described_via({:window, slot}), do: {:window, "window #{slot}"}
end
