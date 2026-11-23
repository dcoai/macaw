defmodule Macaw.State.Apply do
  @moduledoc false
  # Applying an event to a surface's state and what a change makes stale (spec/03 §1.2,
  # §1.3, §1.5): the standard writes, then the cell's `set` and `reset` actions in order,
  # every write judged, all or nothing; no clock is read.

  alias Macaw.Data.Event
  alias Macaw.Layers.Fault
  alias Macaw.State
  alias Macaw.State.{Bound, Changes, Preferences, Reset, Selection, Source}

  @scopes Source.scopes() -- [:local]

  @doc false
  # The scopes a server holds (spec/03 §2.1), every one but `:local`: the ones `apply/3`
  # may name.
  @spec scopes() :: [atom(), ...]
  def scopes, do: @scopes

  @doc false
  # `apply/3`'s opts: `{:ok, scopes, legal}`, every scope by default and no legal values,
  # or their faults. `legal:` is each `values_from` state's current values by name, a set
  # as `Macaw.Surface.legal/2` reads them, spelled, or a list, spelled here into one
  # (spec/07 §2.2, #413).
  @spec options(term()) :: {:ok, [atom()], map()} | {:error, [Fault.t(), ...]}
  def options(opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      unknown =
        for {key, _value} <- opts, key not in [:scopes, :legal], do: {[key], :unknown_key}

      {legal, l} =
        case Keyword.get(opts, :legal, %{}) do
          %{} = legal when not is_struct(legal) ->
            {Map.new(legal, &set/1),
             for(
               {name, values} <- legal,
               not (is_list(values) or is_struct(values, MapSet)),
               do: {[:legal, name], {:type, :list}}
             )}

          _other ->
            {%{}, [{[:legal], {:type, :map}}]}
        end

      {scopes, s} =
        case Keyword.get(opts, :scopes, @scopes) do
          scopes when is_list(scopes) ->
            bad =
              for {scope, i} <- Enum.with_index(scopes),
                  scope not in @scopes,
                  do: {[:scopes, i], {:enum, @scopes}}

            {scopes, bad}

          _other ->
            {[], [{[:scopes], {:type, :list}}]}
        end

      case Fault.sort(unknown ++ s ++ l) do
        [] -> {:ok, scopes, legal}
        faults -> {:error, faults}
      end
    else
      {:error, [{[], {:type, :keyword}}]}
    end
  end

  def options(_opts), do: {:error, [{[], {:type, :keyword}}]}

  @doc false
  # Applies an event's writes to the states of the named scopes; a write to another scope
  # is neither judged nor applied, left to the process that holds it.
  @spec apply(State.t(), Event.t(), [atom()], map()) ::
          {:ok, State.t(), [String.t()]} | {:error, [Fault.t(), ...]}
  def apply(%State{} = state, %Event{} = event, scopes, legal \\ %{}) do
    with {:ok, cell} <- cell(state, event) do
      all =
        for {_kind, name, _value} = write <-
              standard(state, cell, event) ++ actions(state, cell, event, legal),
            scope(state, name) in scopes,
            do: write

      # A visitor's changes to a source's rows are its overlay's (spec/13 §3), held
      # beside the values, judged and applied all or nothing with them.
      {changes, writes} = Enum.split_with(all, &match?({_kind, {:overlay, _source}, _v}, &1))
      {overlays, overlay_faults, moved} = Changes.apply(state, changes)

      {values, faults} =
        Enum.reduce(writes, {state.values, overlay_faults}, &write(state, legal, &1, &2))

      # Only a written state can change, so the changed names are read from the writes.
      changed =
        for {_kind, name, _value} <- writes,
            Map.fetch!(state.values, name) != Map.fetch!(values, name),
            uniq: true,
            do: name

      changed = Enum.sort(changed)

      case Fault.sort(faults ++ Bound.param_faults(state.params, values, changed)) do
        [] -> {:ok, %{state | values: values, overlays: overlays}, moved ++ changed}
        all -> {:error, all}
      end
    end
  end

  # A set's value is judged as the state's and checked against its legal values; a
  # reset's is its initial, judged when the state was built, or its fallback, already
  # checked (spec/03 §1.3).
  defp write(state, legal, {:set, name, value}, {values, faults}) do
    with {:ok, judged} <- judge(state, name, value),
         :ok <- legal(state, name, judged, legal) do
      {Map.put(values, name, judged), faults}
    else
      {:error, reason} -> {values, faults ++ [{[:state, name], reason}]}
    end
  end

  defp write(_state, _legal, {:reset, name, value}, {values, faults}),
    do: {Map.put(values, name, value), faults}

  @doc false
  # The names an event's actions set or reset, in declared order, each once, read from
  # its cell's entry by instance id, so the cost is the cell's actions and the states they
  # reset, never a walk of every cell. Nothing is applied and the event's values are never
  # read. The standard writes aren't actions and aren't among them.
  @spec writes(State.t(), Event.t()) :: {:ok, [String.t()]} | {:error, [Fault.t(), ...]}
  def writes(%State{} = state, %Event{} = event) do
    with {:ok, cell} <- cell(state, event) do
      {:ok, cell.actions |> Enum.flat_map(&set(state, &1, event.name)) |> Enum.uniq()}
    end
  end

  defp set(_state, %{on: on, set: name}, on), do: [name]

  defp set(state, %{on: on, reset: target} = action, on),
    do: Reset.targets(state, target) ++ Changes.names(state, action)

  defp set(state, %{on: on} = action, on), do: Changes.names(state, action)
  defp set(_state, _action, _name), do: []

  # A state's legal values as a set of spellings: a set as given, a list spelled into one.
  defp set({name, values}) when is_list(values),
    do: {name, MapSet.new(values, &Macaw.Surface.Legal.spelled/1)}

  defp set(entry), do: entry

  # The request-time check of a change (spec/07 §2.2): a `values_from` state's value, each
  # of a `multi` one's, among its source's current values as the host read them, a
  # membership test of each written value, whatever the number of legal ones (#413); with
  # none given the change can't be checked, and is refused. `nil` is always legal.
  defp legal(state, name, value, legal), do: check(state, name, value, legal)

  @doc false
  # A value checked against a state's legal values as a change is (spec/07 §2.2), for
  # `apply/3` and `restore/4`: `:ok`, or `{:error, reason}`.
  @spec check(State.t(), String.t(), term(), map()) :: :ok | {:error, term()}
  def check(_state, _name, nil, _legal), do: :ok

  def check(state, name, value, legal) do
    case Map.fetch(state.declared, name) do
      {:ok, %Source{values_from: from}} when from != nil ->
        case Map.fetch(legal, name) do
          {:ok, allowed} ->
            case Enum.find(
                   List.wrap(value),
                   &(not MapSet.member?(allowed, Macaw.Surface.Legal.spelled(&1)) and
                       not own?(state, from, &1))
                 ) do
              nil -> :ok
              illegal -> {:error, {:not_allowed, illegal}}
            end

          :error ->
            {:error, {:unchecked, :values_from}}
        end

      _other ->
        :ok
    end
  end

  # Whether a value is among the visitor's own rows of the source a `values_from` names
  # (spec/13 §3.4): a row the visitor added holds values the source doesn't, and they are
  # legal for this visitor alone.
  defp own?(%State{overlays: overlays}, from, value) when map_size(overlays) > 0 do
    [source, field] = String.split(from, ".")

    case Map.fetch(overlays, source) do
      {:ok, overlay} ->
        MapSet.member?(Macaw.Overlay.values(overlay, field), Macaw.Surface.Legal.spelled(value))

      :error ->
        false
    end
  end

  defp own?(_state, _from, _value), do: false

  @doc false
  # A state's scope: its declared source's; a preference's, the viewer's when the host
  # gives the viewer and the visit's otherwise (spec/03 §1.7.3); `:surface` for the other
  # standard ones (§1.2).
  @spec scope(State.t(), String.t() | {:overlay, String.t()}) :: atom()
  def scope(_state, {:overlay, _source}), do: :session

  def scope(state, name) do
    case Map.fetch(state.declared, name) do
      {:ok, %Source{scope: scope}} ->
        scope

      :error ->
        if name in Preferences.names(), do: Preferences.scope(state.instances), else: :surface
    end
  end

  @doc false
  # Values carried from an owner, each judged as `restore/3` judges a stored one, but
  # already terms: a name the surface has no source by, a value its source refuses or one a
  # bound request param refuses is dropped by path, every other value put, in name order.
  # It costs the values given: each is looked up and put by its name, and the changed
  # names are the given ones put at a value other than the one held, so no pass over every
  # state the surface holds is made (#436).
  @spec put(State.t(), term()) :: {:ok, State.t(), [String.t()], [Fault.t()]}
  def put(%State{} = state, %{} = given) when not is_struct(given) do
    {values, changed, dropped} =
      given
      |> Enum.sort()
      |> Enum.reduce({state.values, [], []}, fn {name, value}, {values, changed, dropped} ->
        at = [:state, name]

        with {:held, true} <- {:held, not local?(state, name)},
             {:known, {:ok, held}} <- {:known, held(values, name)},
             {:judge, {:ok, judged}} <- {:judge, judge(state, name, value)},
             next = Map.put(values, name, judged),
             {:params, []} <- {:params, Bound.param_faults(state.params, next, [name])} do
          {next, if(judged == held, do: changed, else: [name | changed]), dropped}
        else
          {:held, false} -> {values, changed, [{at, {:local_state, name}} | dropped]}
          {:known, :error} -> {values, changed, [{at, {:unknown_state, name}} | dropped]}
          {:judge, {:error, reason}} -> {values, changed, [{at, reason} | dropped]}
          {:params, faults} -> {values, changed, Enum.reverse(faults) ++ dropped}
        end
      end)

    # The given names are visited in name order, each once, so the changed ones are too.
    {:ok, %{state | values: values}, Enum.reverse(changed), Enum.reverse(dropped)}
  end

  def put(%State{} = state, _other), do: {:ok, state, [], [{[:state], {:type, :map}}]}

  # A held state's value by its name; a name that is no state's, or isn't text, is none.
  defp held(values, name) when is_binary(name), do: Map.fetch(values, name)
  defp held(_values, _name), do: :error

  @doc false
  # Whether a name is a `:local` source's, declared but never held (spec/03 §2.1).
  @spec local?(State.t(), term()) :: boolean()
  def local?(%State{declared: declared}, name),
    do: match?({:ok, %Source{scope: :local}}, Map.fetch(declared, name))

  defp cell(state, event) do
    case Map.fetch(state.cells, event.instance) do
      :error ->
        {:error, [{[:instance], {:unknown_instance, event.instance}}]}

      {:ok, cell} ->
        if event.name in cell.events,
          do: {:ok, cell},
          else: {:error, [{[:name], {:undeclared, event.name}}]}
    end
  end

  # The standard writes (spec/03 §1.2), by the rule the wire reads values by. A `"reset"`
  # from a component writing `window` is the window's reset, an event of its own: the
  # window goes back to its initial value, whatever the event carries (§1.7.4).
  # It is the one-state case of the `reset` action (§1.3).
  defp standard(state, %{writes: writes}, %Event{name: "reset", identity: nil})
       when is_list(writes) do
    if "window" in writes,
      do:
        for(
          {name, value} <- elem(Reset.values(state, ["window"], %{}), 0),
          do: {:reset, name, value}
        ),
      else: []
  end

  defp standard(_state, cell, %Event{identity: identity, value: value}) do
    case write_kind(cell.writes, identity, value) do
      "selection" -> [{:set, "selection", identity}]
      "window" -> [{:set, "window", value}]
      nil -> []
    end
  end

  @doc false
  # Which standard state an event writes (spec/03 §1.2), one rule for the wire and for
  # apply/2: an identity writes `selection`; no identity and a value that is `nil` or a map
  # writes `window`; each only from a component writing it.
  @spec write_kind([String.t()], term(), term()) :: String.t() | nil
  def write_kind(writes, identity, value) do
    cond do
      identity != nil and "selection" in writes -> "selection"
      identity == nil and (value == nil or is_map(value)) and "window" in writes -> "window"
      true -> nil
    end
  end

  # The cell's actions on the event, in their declared order: a set reads only its path,
  # and a reset writes each state it takes back at its reset value (spec/03 §1.3).
  defp actions(state, cell, event, legal) do
    for %{on: on} = action <- cell.actions,
        on == event.name,
        write <- action(state, action, event, legal),
        do: write
  end

  defp action(_state, %{set: set, value: {:event, path}}, event, _legal),
    do: [{:set, set, read(event, path)}]

  defp action(state, %{reset: target} = action, _event, legal) do
    {values, _dropped} = Reset.values(state, Reset.targets(state, target), legal)
    for({name, value} <- values, do: {:reset, name, value}) ++ Changes.writes(state, action, nil)
  end

  # A row added or removed (spec/13 §3): the event's value is the row, or the identity.
  defp action(state, %{add: _source} = action, event, _legal),
    do: Changes.writes(state, action, event.value)

  defp action(state, %{remove: _source} = action, event, _legal),
    do: Changes.writes(state, action, event.value)

  defp action(_state, _navigate, _event, _legal), do: []

  @doc false
  # The field of an event an event path names (spec/03 §1.3): only that field is read, and
  # one the event doesn't carry reads `nil`.
  @spec read(Event.t(), atom() | list()) :: term()
  def read(event, :value), do: event.value
  def read(event, :identity), do: event.identity
  def read(event, [:value, key]), do: entry(event.value, key)
  def read(event, [:identity, field]), do: entry(event.identity, field)
  def read(event, [:row, field]), do: entry(event.row, field)

  # A map's entry by name: a string key, or an atom key spelled as it, never making an atom.
  defp entry(%{} = map, name) when not is_struct(map) do
    case Map.fetch(map, name) do
      {:ok, value} ->
        value

      :error ->
        Enum.find_value(map, fn {key, value} ->
          if is_atom(key) and Atom.to_string(key) == name, do: {:found, value}
        end)
        |> found()
    end
  end

  defp entry(_other, _name), do: nil

  defp found({:found, value}), do: value
  defp found(nil), do: nil

  @doc false
  # A value judged as the state's: a declared source's type and values, or a standard one's.
  @spec judge(State.t(), String.t(), term()) :: {:ok, term()} | {:error, term()}
  def judge(state, name, value) do
    case Map.fetch(state.declared, name) do
      {:ok, source} ->
        Source.judge(source, value)

      :error when name in ["shortcuts", "theme", "units", "zone"] ->
        Preferences.judge(name, value)

      :error ->
        linked(state, name, standard_value(name, value))
    end
  end

  # A selection is held in canonical names, through the surface's links (spec/03 §7).
  defp linked(state, "selection", {:ok, identity}) do
    case Selection.canonical(state.links, identity) do
      {:ok, canonical} -> {:ok, canonical}
      :error -> {:error, {:type, :identity}}
    end
  end

  defp linked(_state, _name, judged), do: judged

  defp standard_value(_name, nil), do: {:ok, nil}

  defp standard_value("selection", value) do
    if scalar?(value) or identity?(value), do: {:ok, value}, else: {:error, {:type, :identity}}
  end

  # A window's `as_of: nil` is no `as_of`, held without it, so one window has one term
  # (and one text: persistence writes no `as_of` that isn't a time).
  defp standard_value("window", value) do
    if window?(value),
      do: {:ok, if(Map.get(value, :as_of) == nil, do: Map.delete(value, :as_of), else: value)},
      else: {:error, {:type, :window}}
  end

  defp scalar?(value),
    do:
      is_binary(value) or is_number(value) or (is_atom(value) and value not in [nil]) or
        match?(%DateTime{}, value)

  defp identity?(%{} = value) when not is_struct(value) and map_size(value) > 0,
    do: Enum.all?(value, fn {field, v} -> Macaw.Layers.Names.name?(field) and scalar?(v) end)

  defp identity?(_other), do: false

  # `%{last: seconds}` or `%{from: t, to: t}` in UTC, a numeric range `%{from: n, to: n}`,
  # or a box `%{box: %{west, south, east, north}}` as macaw_data serves it, each with an
  # optional `as_of` (spec/03 §1.2).
  defp window?(%{} = window) when not is_struct(window) do
    {as_of, rest} = Map.pop(window, :as_of)

    (as_of == nil or utc?(as_of)) and
      case rest do
        %{last: seconds} when map_size(rest) == 1 ->
          is_number(seconds) and seconds > 0

        %{from: from, to: to} when map_size(rest) == 2 and is_number(from) and is_number(to) ->
          from <= to

        %{from: from, to: to} when map_size(rest) == 2 ->
          utc?(from) and utc?(to) and DateTime.compare(from, to) != :gt

        %{box: box} when map_size(rest) == 1 ->
          Macaw.Data.Source.Request.box?(box)

        _other ->
          false
      end
  end

  defp window?(_other), do: false

  defp utc?(%DateTime{time_zone: "Etc/UTC"}), do: true
  defp utc?(_other), do: false

  @doc false
  # What a change makes stale, read from the reader index the validated surface carries
  # (`Bound.readers/2`): only the changed names' entries are read, so the cost is their
  # readers', never a walk of every reader. One name's entry is the answer as it stands;
  # several are merged in reading order, each reader once.
  @spec affected(State.t(), [String.t()]) :: %{
          fetch: [{String.t(), String.t()}],
          render: [String.t()]
        }
  def affected(%State{readers: readers}, names) do
    entries =
      for name <- Enum.uniq(names), {:ok, entry} <- [Map.fetch(readers, name)], do: entry

    case entries do
      [] ->
        %{fetch: [], render: []}

      [entry] ->
        %{fetch: unplaced(entry.fetch), render: unplaced(entry.render)}

      several ->
        %{
          fetch: several |> Enum.flat_map(& &1.fetch) |> merged(),
          render: several |> Enum.flat_map(& &1.render) |> merged()
        }
    end
  end

  defp merged(placed), do: placed |> Enum.sort() |> Enum.dedup() |> unplaced()

  defp unplaced(placed), do: Enum.map(placed, &elem(&1, 1))
end
