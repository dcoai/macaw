defmodule Macaw.State do
  @moduledoc """
  The state of one validated surface (spec/03 §1.5): the value of each of its state
  sources, its declared ones and the two standard ones, `selection` and `window`.

  A pure value: it holds no process, no clock and no reference to a host, so two states
  built from equal inputs are equal. A host builds one with `new/2` and renders at it by
  giving it to `Macaw.Surface.show/2`, `fetch/2` or `render/3` as `state:`. A click
  reaches the host as one LiveView event, which `event/3` reads, `apply/2` applies and
  `affected/2` says what to fetch and render again:

      def handle_event("mw-event", params, socket) do
        with {:ok, event} <- Macaw.State.event(socket.assigns.validated, params, now()),
             {:ok, state, changed} <- Macaw.State.apply(socket.assigns.state, event) do
          {:noreply, show(socket, state, Macaw.State.affected(state, changed))}
        else
          {:error, _faults} -> {:noreply, socket}
        end
      end

  A surface's declared state sources are `Macaw.State.Source`s.
  """

  alias Macaw.Layers.{Fault, Names}
  alias Macaw.Data.Event
  alias Macaw.State.{Apply, Bound, Persist, Source, Wire}
  alias Macaw.Surface.Validated

  @standard ~w(selection window)

  @enforce_keys [
    :surface,
    :declared,
    :values,
    :initial,
    :cells,
    :params,
    :readers,
    :selection,
    :links,
    :identities
  ]
  defstruct [
    :surface,
    :declared,
    :values,
    :initial,
    :cells,
    :params,
    :readers,
    :selection,
    :links,
    :identities
  ]

  @typedoc """
  A surface's state: `surface` its surface's name, `declared` its state sources by name,
  the declared and the per-cell ones (`Macaw.Surface.Validated`'s `state`), `values`
  every state source's value by name, and what applying an event needs,
  copied from the validated surface: `cells`, each cell's declared events, standard writes
  and actions by its instance id, the validated surface's `events` index; `params`, each slot with request params bound to state,
  by its params' path; `readers`, each state's readers by its name, the validated
  surface's index, which `affected/2` reads; `initial`,
  every value as `new/2` built it, which persistence leaves unwritten; `selection`, the
  type of each identity field the cells writing `selection` agree on, which a restored
  selection is read by, by its own name and its canonical one; `links`, the surface's
  links, which `selection` is written through; `identities`, the validated surface's
  index of the cells the selection is handed to, which `selection/2` reads.
  """
  @type t :: %__MODULE__{
          surface: String.t(),
          declared: %{String.t() => Source.t()},
          values: %{String.t() => term()},
          initial: %{String.t() => term()},
          cells: %{String.t() => map()},
          params: [{[term(), ...], map()}],
          readers: %{String.t() => map()},
          selection: %{String.t() => atom()},
          links: %{String.t() => String.t()},
          identities: %{String.t() => %{String.t() => [String.t(), ...]}}
        }

  @doc """
  The state of a validated surface at every state source's initial value (spec/03 §1.5):
  `{:ok, state}`, or every fault at once, by path.

  `opts`: `host:`, the host's values for the `{:host, key}` initials, a map of name to
  value, `%{}` by default. Its faults, each at `[:state, name, :initial]`: a key the host
  doesn't give, `{:missing_host, key}`; a value not of the type, `{:type, type}`; a value
  outside `values`, `{:not_allowed, value}`. An initial value bound into a request param
  that the source's declared param refuses is the param's faults at `[:cells, cell, :slots,
  slot, :params | path]` (a source shorthand's at `[:cells, cell, :params | path]`). Opts
  that aren't a keyword list are `{[], {:type, :keyword}}`, an unknown opt `{[key],
  :unknown_key}`, and a `host:` that isn't a map `{[:host], {:type, :map}}`.
  """
  @spec new(Validated.t(), keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(validated, opts \\ [])

  def new(%Validated{} = validated, opts) when is_list(opts) do
    if Keyword.keyword?(opts),
      do: built(validated, opts),
      else: {:error, [{[], {:type, :keyword}}]}
  end

  def new(%Validated{}, _opts), do: {:error, [{[], {:type, :keyword}}]}

  defp built(validated, opts) do
    unknown = for {key, _value} <- opts, key != :host, do: {[key], :unknown_key}

    {host, h} =
      case Keyword.get(opts, :host, %{}) do
        %{} = host when not is_struct(host) ->
          {Map.new(host, fn {key, value} -> {Names.name(key), value} end), []}

        _other ->
          {%{}, [{[:host], {:type, :map}}]}
      end

    declared = validated.state

    {values, initial} =
      Enum.reduce(declared, {%{}, []}, fn {name, source}, {values, faults} ->
        case initial(source, host) do
          {:ok, value} -> {Map.put(values, name, value), faults}
          {:error, reason} -> {values, [{[:state, name, :initial], reason} | faults]}
        end
      end)

    values = Map.merge(Map.new(@standard, &{&1, nil}), values)
    bound = Bound.bound_params(validated)
    params = Bound.param_faults(bound, values, Map.keys(values))

    case Fault.sort(unknown ++ h ++ initial ++ params) do
      [] ->
        cells = validated.events

        {:ok,
         %__MODULE__{
           surface: validated.surface.name,
           declared: declared,
           values: values,
           initial: values,
           cells: cells,
           params: bound,
           readers: validated.readers,
           selection: selection_fields(cells, validated.surface.links),
           links: validated.surface.links,
           identities: validated.identities
         }}

      faults ->
        {:error, faults}
    end
  end

  # The identity fields of the cells writing `selection`, where every one that has a field
  # gives it the same type, each by its own name and by its canonical one (spec/03 §7), the
  # name a written selection holds it by.
  defp selection_fields(cells, links) do
    for {_instance, %{writes: writes, fields: fields}} <- cells,
        "selection" in writes,
        {field, type} <- fields,
        name <- Enum.uniq([field, Macaw.Surface.Links.canonical(links, field)]) do
      {name, type}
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

  defp initial(%Source{initial: {:host, key}} = source, host) do
    case Map.fetch(host, key) do
      {:ok, value} -> Source.judge(source, value)
      :error -> {:error, {:missing_host, key}}
    end
  end

  defp initial(%Source{initial: initial}, _host), do: {:ok, initial}

  @doc """
  A state source's value: `{:ok, value}`, or `:error` for a name the surface has no state
  source by.
  """
  @spec get(t(), String.t()) :: {:ok, term()} | :error
  def get(%__MODULE__{values: values}, name), do: Map.fetch(values, name)

  @doc "Every state source's value, by name."
  @spec values(t()) :: %{String.t() => term()}
  def values(%__MODULE__{values: values}), do: values

  @doc """
  The selection a cell is handed, in its own fields (spec/03 §1.7): `{:ok, selection}`,
  or `:error` for a cell the selection isn't handed to. It is handed to each `:contained`
  cell whose slots' sources declare identity fields, through its `bound/3` transition as
  `bound(value, "selection", selection)`, and `affected/2` renders those cells again when
  `selection` changes.

  The selection is `nil`, nothing selected, or one entry per field of the identity, in
  name order, `[%{fields: [field], value: value}]`: each with the cell's identity fields
  that are that field through the surface's `links` (spec/03 §7), the field itself among
  them, and the value. A cell with no field for some field of the identity is handed
  `nil`, since none of its rows can hold it. A scalar selection names no field: it is one
  entry over the cell's fields of its one identity, and `nil` for a cell of several.
  """
  @spec selection(t(), String.t()) ::
          {:ok, nil | [%{fields: [String.t(), ...], value: term()}]} | :error
  def selection(%__MODULE__{identities: identities, values: values}, cell) do
    case Map.fetch(identities, cell) do
      {:ok, fields} ->
        {:ok, Macaw.State.Selection.handed(fields, Map.fetch!(values, "selection"))}

      :error ->
        :error
    end
  end

  @doc """
  Applies one event (spec/03 §1.5): `{:ok, state, changed}`, `changed` the names whose
  values changed, in name order, or `{:error, faults}` with nothing applied.

  What runs, in order: the event's standard writes (§1.2), from the cell whose instance id
  is the event's `instance`: an event with an identity writes `selection`, and one with no
  identity whose value is `nil` or a map writes `window`, each only from a component that
  declares `writes` of it; then that cell's actions on the event's `name`, in their
  declared order (§1.3), the later of two on one state winning. Only the paths an action
  names are read from the event. Every write is judged, and if any fails none is applied.

  Its faults, every one at once: an instance that is no cell, `{:unknown_instance,
  instance}` at `[:instance]`; a name the component doesn't declare, `{:undeclared, name}`
  at `[:name]`; a value not of the state's type, `{:type, type}` at `[:state, name]`; one
  outside its `values`, `{:not_allowed, value}` there; a value bound into a request param
  that the source's declared param refuses, the param's faults at its path. No clock is
  read: the event's `time` is its own.
  """
  @spec apply(t(), Event.t()) :: {:ok, t(), [String.t()]} | {:error, [Fault.t(), ...]}
  def apply(%__MODULE__{} = state, %Event{} = event),
    do: Apply.apply(state, event, Apply.scopes())

  @doc """
  Applies one event to the states of the named scopes (spec/03 §1.5, §2.1): `apply/2`'s
  answer, a write to a state of another scope neither judged nor applied, left to the
  process that holds it. `apply/2` is `apply/3` with every scope.

  A `:shared` owner applies an event with `scopes: [:shared]`, and a viewer applies its own
  with every other scope, sending the event to the owner (macaw_live 04 §4); the cell, the
  event's name and every write to a named scope are judged as `apply/2` judges them.

  `opts`: `scopes:`, a list of `:surface` and `:shared`, every scope by default. Opts that
  aren't a keyword list are `{[], {:type, :keyword}}`, an unknown opt `{[key],
  :unknown_key}`, a `scopes:` that isn't a list `{[:scopes], {:type, :list}}`, and an entry
  that is no scope `{[:scopes, i], {:enum, [:surface, :shared]}}`; nothing is applied.

      iex> surface = Macaw.Surface.build!("wall", state: %{"pick" => %{type: :text, scope: :shared}}, cells: [{"macaw.table", source: "services", actions: [%{on: "sort", set: "pick", value: {:event, [:value, "sort"]}}]}])
      iex> sources = %{"services" => {%Macaw.Test.Rows{}, nil}}
      iex> {:ok, validated} = Macaw.Surface.validate(surface, Macaw.Registry.new!([Macaw.Builtin]), sources)
      iex> {:ok, state} = Macaw.State.new(validated)
      iex> {:ok, event} = Macaw.Data.Event.new(name: "sort", instance: "wall-table_services", value: %{"sort" => "v"}, initiator: :visitor, time: ~U[2026-11-11 12:00:00Z])
      iex> {:ok, _owner, changed} = Macaw.State.apply(state, event, scopes: [:shared])
      iex> changed
      ["pick"]
      iex> {:ok, _viewer, changed} = Macaw.State.apply(state, event, scopes: [:surface])
      iex> changed
      []
  """
  @spec apply(t(), Event.t(), keyword()) :: {:ok, t(), [String.t()]} | {:error, [Fault.t(), ...]}
  def apply(%__MODULE__{} = state, %Event{} = event, opts) do
    with {:ok, scopes} <- Apply.options(opts), do: Apply.apply(state, event, scopes)
  end

  @doc """
  Puts values carried from an owner into the state (spec/03 §1.5, §2.1): `{:ok, state,
  changed, dropped}`, `changed` the names whose values changed, in name order. A mirror of
  a `:shared` owner puts the owner's values into its own state as they are published, and
  takes them whole when it joins (macaw_live 04 §4).

  The values are a map of name to value, already terms, and each is judged as `restore/3`
  judges a stored one: one that can't be used is left out and named in `dropped`, by path,
  never raised, and every other is put. A name the surface has no source by is
  `{:unknown_state, name}` at `[:state, name]`; a value not of the type `{:type, type}`
  there; one outside the values `{:not_allowed, value}` there; one a bound request param
  refuses, the param's faults at its path. Values that aren't a map are `{[:state],
  {:type, :map}}`, and nothing is put.
  """
  @spec put(t(), term()) :: {:ok, t(), [String.t()], [Fault.t()]}
  def put(%__MODULE__{} = state, values), do: Apply.put(state, values)

  @doc """
  The state written into a host's persistence (spec/03 §3): `persistence.store/3` of the
  carrier, under the surface's name, of every persisted state source whose value isn't
  its initial one, each as text. A source declared `persist: false` is never written; with
  `Macaw.State.Persistence.None` nothing is.

      iex> surface = Macaw.Surface.build!("status", cells: [{"macaw.table", source: "services"}])
      iex> sources = %{"services" => {%Macaw.Test.Rows{}, nil}}
      iex> {:ok, validated} = Macaw.Surface.validate(surface, Macaw.Registry.new!([Macaw.Builtin]), sources)
      iex> {:ok, state} = Macaw.State.new(validated)
      iex> {:ok, event} = Macaw.Data.Event.new(name: "sort", instance: "status-table_services", value: %{"sort" => "v", "order" => "desc"}, initiator: :visitor, time: ~U[2026-11-11 12:00:00Z])
      iex> {:ok, state, _changed} = Macaw.State.apply(state, event)
      iex> Macaw.State.persist(state, Macaw.State.Persistence.Url, %{"page" => "2"})
      %{"page" => "2", "status" => %{"table_services.order" => "desc", "table_services.sort" => "v"}}
  """
  @spec persist(t(), module(), term()) :: term()
  def persist(%__MODULE__{} = state, persistence, carrier) when is_atom(persistence),
    do: Persist.persist(state, persistence, carrier)

  @doc """
  The state with the values a host's persistence holds for it (spec/03 §3): `{:ok, state,
  dropped}`. The carrier is untrusted, so each value is read and judged as `apply/2` judges
  an event's, and one that can't be used is left out and named in `dropped`, by path, never
  raised: a name the surface has no source by, `{:unknown_state, name}`; a source declared
  `persist: false`, `:not_persisted`; text not of the source's type, `{:type, type}`; a value
  outside its values, `{:not_allowed, value}`; a value bound into a request param that the
  source refuses, the param's faults. What loads that isn't a map is `{[:state], {:type,
  :map}}`, and nothing is restored.
  """
  @spec restore(t(), module(), term()) :: {:ok, t(), [Fault.t()]}
  def restore(%__MODULE__{} = state, persistence, carrier) when is_atom(persistence),
    do: Persist.restore(state, persistence, carrier)

  @doc """
  The state's snapshot (spec/03 §4): `%Macaw.State.Snapshot{}`, what persistence holds
  of the state, less each source declared `snapshot: false`: the current value of every
  persisted source that isn't its initial one, each a state and its text as `persist/3`
  writes it, in name order. A value never changed restores at its source's initial value.
  It holds no identity, of a viewer or of anyone, so it restores for whoever restores it.
  A value with no text form (a theme color) isn't held.

      iex> surface = Macaw.Surface.build!("status", cells: [{"macaw.table", source: "services"}])
      iex> sources = %{"services" => {%Macaw.Test.Rows{}, nil}}
      iex> {:ok, validated} = Macaw.Surface.validate(surface, Macaw.Registry.new!([Macaw.Builtin]), sources)
      iex> {:ok, fresh} = Macaw.State.new(validated)
      iex> {:ok, event} = Macaw.Data.Event.new(name: "sort", instance: "status-table_services", value: %{"sort" => "v", "order" => "desc"}, initiator: :visitor, time: ~U[2026-11-11 12:00:00Z])
      iex> {:ok, state, _changed} = Macaw.State.apply(fresh, event)
      iex> snapshot = Macaw.State.snapshot(state)
      iex> snapshot.states
      [%{state: "table_services.order", value: "desc"}, %{state: "table_services.sort", value: "v"}]
      iex> {:ok, restored, []} = Macaw.State.restore_snapshot(fresh, snapshot)
      iex> restored.values == state.values
      true
  """
  @spec snapshot(t()) :: Macaw.State.Snapshot.t()
  def snapshot(%__MODULE__{} = state), do: Persist.snapshot(state)

  @doc """
  The state with a snapshot's values (spec/03 §4): `{:ok, state, dropped}`. A snapshot is
  untrusted, saved under another schema perhaps, so each value is read and judged as
  `restore/3` judges it, against each source's current declaration, and one that can't be
  used is left out and named in `dropped`, by path, never raised: `restore/3`'s faults, and
  a source that no longer persists or is declared `snapshot: false`, `:not_snapshotted`.
  An entry that isn't a state and its value is `{:type, :entry}` at `[:snapshot, :states,
  i]`. A snapshot of another surface is `{[:snapshot, :surface], {:surface_mismatch,
  name}}`, and what isn't a snapshot `{[:snapshot], {:type, :snapshot}}`: nothing is
  restored.
  """
  @spec restore_snapshot(t(), term()) :: {:ok, t(), [Fault.t()]}
  def restore_snapshot(%__MODULE__{} = state, snapshot),
    do: Persist.restore_snapshot(state, snapshot)

  @doc """
  What a change of the named states makes stale (spec/03 §1.5): `%{fetch: [{cell, slot}],
  render: [cell]}`, both in the surface's reading order. `fetch` is the slots whose request
  params are bound to a changed state, the slots of a cell with a setting bound to one
  (its order and budget read its settings), the slots bound to one (delivered again from
  it), and, when `window` changed, the slots whose source has a window field, of any kind;
  `render` is the cells with a setting bound to a changed state and every cell with a slot
  in `fetch`. A name the state has no source by is ignored.

  It costs the readers of the changed names, never a walk of every reader: it reads their
  entries in the index the validated surface built once, `Macaw.Surface.Validated`'s
  `readers`.
  """
  @spec affected(t(), [String.t()]) :: %{fetch: [{String.t(), String.t()}], render: [String.t()]}
  def affected(%__MODULE__{} = state, names) when is_list(names), do: Apply.affected(state, names)

  @doc """
  Reads the LiveView event a click sends (spec/03 §1.6) into an event: `{:ok,
  %Macaw.Data.Event{}}` with `initiator: :visitor` and `time: now`, or every fault at once.
  The payload is the viewer's, so each fault is a value, never a raise:

    * params that aren't a map holding `"mw"`: `{[], {:type, :event_params}}`;
    * a payload over 8 KiB: `{[:mw], {:limit, :bytes, 8192, size}}`, left unread; text that
      isn't JSON: `{[:mw], :json}`; a JSON value that isn't an object: `{[:mw], {:type,
      :map}}`; another key: `:unknown_key` at it; a missing `instance` or `name`:
      `:required` there;
    * an instance that is no cell: `{:unknown_instance, id}` at `[:instance]`; a name its
      component doesn't declare: `{:undeclared, name}` at `[:name]`; an identity that isn't
      `null` or an object of names to scalars: `{:type, :identity}` at `[:identity]`.

  This is the wire's inbound edge: the event holds terms, never JSON spelling, each value
  read by where it goes (spec/03 §1.6), the counterpart of what macaw_component's
  `Client.event/3` writes:

    * **a window write** (no identity, an object or `null` value, from a component
      writing `window`): the keys `"last"`, `"from"`, `"to"`, `"as_of"` and `"box"` read
      as atoms, the times as UTC `DateTime`s, a number `from` and `to` as it arrived, and
      a box's `"west"`, `"south"`, `"east"` and `"north"` as atoms; another key is
      `:unknown_key` at `[:value, key]` (a box's at `[:value, "box", key]`). Whether they
      make a window is `apply/2`'s to judge;
    * **an identity's field:** by its type in the cell's slot schemas, where they agree,
      else by the type of a state an action sets from it;
    * **a value an action sets,** at `:value` or `[:value, key]`: by that state's type.

  A time is read from ISO 8601 text with an offset, a point from `[lon, lat]`, a color
  from CSS color text, and `null` is `nil` for each; a value not in its type's form is
  `{:type, type}` at its path. Strings, numbers, booleans, and lists and objects of them
  are terms as they are.

  It costs the event's cell, never the surface's others: it reads that cell's entry in the
  index the validated surface built once, `Macaw.Surface.Validated`'s `events`, so a runtime
  hands it the whole validated surface.
  """
  @spec event(Validated.t(), term(), DateTime.t()) ::
          {:ok, Event.t()} | {:error, [Fault.t(), ...]}
  def event(%Validated{} = validated, params, %DateTime{} = now),
    do: Wire.event(validated, params, now)

  @doc """
  The instance a wire payload names (spec/03 §1.6): `{:ok, instance}`, or `:error`. A
  runtime holding several surfaces routes an `"mw-event"` by it without reading JSON
  itself; `event/3` then reads the payload for the surface it names.

  The payload is the viewer's, so anything else is `:error`, never a raise: params that
  aren't a map holding `"mw"`, a payload over 8 KiB (left unread), text that isn't JSON, a
  JSON value that isn't an object, and an `instance` missing or not a string. Whether the
  instance is a cell of a surface is `event/3`'s to judge.

      iex> Macaw.State.instance(%{"mw" => ~s({"instance": "status-table_services", "name": "sort"})})
      {:ok, "status-table_services"}
      iex> Macaw.State.instance(%{"mw" => "not json"})
      :error
  """
  @spec instance(term()) :: {:ok, String.t()} | :error
  def instance(params), do: Wire.named(params)

  @doc false
  # The state a call renders at (spec/06 §3.5–§3.7): the one given, which must be of this
  # surface, or every source at its initial value. `{:ok, state}` or its faults at `[:state]`.
  @spec resolve(Validated.t(), term()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def resolve(%Validated{} = validated, nil), do: new(validated)

  def resolve(%Validated{surface: surface} = validated, %__MODULE__{} = state) do
    if state.surface == surface.name and state.declared == validated.state,
      do: {:ok, state},
      else: {:error, [{[:state], {:surface_mismatch, state.surface}}]}
  end

  def resolve(%Validated{}, _other), do: {:error, [{[:state], {:type, :state}}]}

  @doc """
  The five fields of an event an action may read (spec/03 §1.3): macaw_component's list,
  `Macaw.Component.Declarations.event_paths/0`, the one its default actions take, `"key"`
  and `"field"` standing for any name. They are the event's value, an entry of a map
  value, its identity, a field of a map identity, and a field of its row.

      iex> Macaw.State.event_paths()
      [{:event, :value}, {:event, [:value, "key"]}, {:event, :identity},
       {:event, [:identity, "field"]}, {:event, [:row, "field"]}]
  """
  @spec event_paths() :: [{:event, atom() | [atom() | String.t()]}, ...]
  defdelegate event_paths, to: Macaw.Component.Declarations

  @doc """
  An event path as an action holds it: `{:ok, path}`, its key or field a name read as its
  spelling, or `:error` for a term that is none of the five.

      iex> Macaw.State.event_path({:event, [:value, :sort]})
      {:ok, {:event, [:value, "sort"]}}
      iex> Macaw.State.event_path({:event, :row})
      :error
  """
  @spec event_path(term()) :: {:ok, {:event, atom() | [atom() | String.t()]}} | :error
  def event_path({:event, word}) when word in [:value, :identity], do: {:ok, {:event, word}}

  def event_path({:event, [word, key]}) when word in [:value, :identity, :row] do
    case Macaw.Layers.Names.name(key) do
      name when is_binary(name) and name != "" -> {:ok, {:event, [word, name]}}
      _other -> :error
    end
  end

  def event_path(_other), do: :error

  @doc """
  The standard state sources' names (spec/03 §1.2): `selection` and `window`, which exist
  on every surface undeclared. Their types are macaw_component's
  (`Macaw.Component.State.standard/0`).
  """
  @spec standard() :: [String.t(), ...]
  def standard, do: @standard

  @doc "A standard state source's type: `:identity` for `selection`, `:window` for `window`."
  @spec standard_type(String.t()) :: atom()
  def standard_type(name) when name in @standard do
    [type] = Map.fetch!(Macaw.Component.State.standard(), name)
    type
  end
end
