defmodule Macaw.State.Persist do
  @moduledoc false
  # A state persisted and restored through a host's persistence (spec/03 §3): what is
  # written (each persisted source whose value isn't its initial one, as text), and what
  # is read back (each value judged as `apply/2` judges it, and dropped by path when it
  # can't be used); and a state snapshot (§4), taken and restored the same way.

  alias Macaw.State
  alias Macaw.State.{Apply, Bound, Snapshot, Text}

  @doc false
  @spec persist(State.t(), module(), term()) :: term()
  def persist(%State{} = state, persistence, carrier) do
    # A value with no text form (a theme color) isn't written: a reload starts it over.
    values =
      for {name, value} <- state.values,
          persisted?(state, name),
          value != Map.fetch!(state.initial, name),
          {:ok, text} <- [Text.write(shape(state, name), value)],
          into: %{},
          do: {name, text}

    carrier |> persistence.store(state.surface, values) |> changes(state, persistence)
  end

  # The visitor's changes held `:session` (spec/13 §3.1), under the surface's own key for
  # them, `"<surface>:changes"`, as text: never through a URL, which anyone can be handed.
  defp changes(carrier, _state, Macaw.State.Persistence.Url), do: carrier

  defp changes(carrier, state, persistence) do
    case Macaw.State.Changes.dump(state, [:session]) do
      nil -> persistence.store(carrier, changes_key(state), %{})
      text -> persistence.store(carrier, changes_key(state), %{"overlays" => text})
    end
  end

  defp changes_key(state), do: state.surface <> ":changes"

  # The changes held `:session` read back from their key, each row judged again.
  defp restored_changes(state, Macaw.State.Persistence.Url, _carrier), do: {:ok, state, []}

  defp restored_changes(%State{policies: policies} = state, _persistence, _carrier)
       when map_size(policies) == 0,
       do: {:ok, state, []}

  defp restored_changes(state, persistence, carrier) do
    case persistence.load(carrier, changes_key(state)) do
      %{"overlays" => text} -> Macaw.State.Changes.load(state, text, [:session])
      _none -> {:ok, state, []}
    end
  end

  @doc false
  @spec restore(State.t(), module(), term(), map() | nil) :: {:ok, State.t(), [term()]}
  def restore(%State{} = state, persistence, carrier, legal \\ nil) do
    case persistence.load(carrier, state.surface) do
      %{} = loaded when not is_struct(loaded) ->
        {values, dropped} =
          loaded
          |> Enum.sort()
          |> Enum.reduce({state.values, []}, &restored(state, &1, &2, {:persist, legal}))

        {:ok, state, changes} = restored_changes(%{state | values: values}, persistence, carrier)
        {:ok, state, Enum.reverse(dropped) ++ changes}

      _other ->
        {:ok, state, changes} = restored_changes(state, persistence, carrier)
        {:ok, state, [{[:state], {:type, :map}} | changes]}
    end
  end

  @doc false
  @spec snapshot(State.t()) :: Snapshot.t()
  def snapshot(%State{} = state) do
    # What persistence would write: each value that isn't its initial one, so a value never
    # changed restores at the initial its source declares then. One with no text form (a
    # theme color) isn't held.
    states =
      for {name, value} <- Enum.sort(state.values),
          kept?(state, name, :snapshot),
          value != Map.fetch!(state.initial, name),
          {:ok, text} <- [Text.write(shape(state, name), value)],
          do: %{state: name, value: text}

    %Snapshot{surface: state.surface, states: states}
  end

  @doc false
  @spec restore_snapshot(State.t(), term()) :: {:ok, State.t(), [term()]}
  def restore_snapshot(%State{} = state, %Snapshot{surface: surface, states: states})
      when surface == state.surface and is_list(states) do
    {values, dropped} =
      states
      |> Enum.with_index()
      |> Enum.reduce({state.values, []}, fn
        {%{state: name, value: text}, _i}, acc ->
          restored(state, {name, text}, acc, {:snapshot, nil})

        {_other, i}, {values, dropped} ->
          {values, [{[:snapshot, :states, i], {:type, :entry}} | dropped]}
      end)

    {:ok, %{state | values: values}, Enum.reverse(dropped)}
  end

  def restore_snapshot(%State{} = state, %Snapshot{surface: surface, states: states})
      when is_list(states),
      do: {:ok, state, [{[:snapshot, :surface], {:surface_mismatch, surface}}]}

  def restore_snapshot(%State{} = state, %Snapshot{}),
    do: {:ok, state, [{[:snapshot, :states], {:type, :list}}]}

  def restore_snapshot(%State{} = state, _other),
    do: {:ok, state, [{[:snapshot], {:type, :snapshot}}]}

  # One stored value: read by its source's shape, judged as apply/2 judges it, and judged
  # by any request param it is bound into; any failure drops it, reported at its path.
  # `kind` says what may hold it: persistence (`persist`), or a snapshot (`snapshot`); with
  # `legal` (restore/4's), a value is checked against them as a change is (spec/07 §2.2):
  # a `values_from` state's, and any other state's given an entry.
  defp restored(state, {name, text}, {values, dropped}, {kind, legal}) do
    at = [:state, name]

    with {:held, true} <- {:held, not Apply.local?(state, name)},
         {:known, true} <- {:known, is_binary(name) and Map.has_key?(state.values, name)},
         {:persisted, true} <- {:persisted, kept?(state, name, kind)},
         {:read, {:ok, value}} <- {:read, Text.read(shape(state, name), text, state.selection)},
         {:judge, {:ok, judged}} <- {:judge, Apply.judge(state, name, value)},
         {:judge, :ok} <- {:judge, legal(state, name, judged, legal)},
         next = Map.put(values, name, judged),
         {:params, []} <- {:params, Bound.param_faults(state.params, next, [name])} do
      {next, dropped}
    else
      {:held, false} -> {values, [{at, {:local_state, name}} | dropped]}
      {:known, false} -> {values, [{at, {:unknown_state, name}} | dropped]}
      {:persisted, false} -> {values, [{at, refusal(kind)} | dropped]}
      {:read, :error} -> {values, [{at, {:type, type(state, name)}} | dropped]}
      {:judge, {:error, reason}} -> {values, [{at, reason} | dropped]}
      {:params, faults} -> {values, Enum.reverse(faults) ++ dropped}
    end
  end

  defp legal(_state, _name, _value, nil), do: :ok

  defp legal(state, name, value, legal) do
    with :ok <- Apply.check(state, name, value, legal) do
      case Map.fetch(legal, name) do
        {:ok, allowed} ->
          case Enum.find(
                 List.wrap(value),
                 &(not MapSet.member?(allowed, Macaw.Surface.Legal.spelled(&1)))
               ) do
            nil -> :ok
            illegal -> {:error, {:not_allowed, illegal}}
          end

        _unchecked ->
          :ok
      end
    end
  end

  defp persisted?(state, name), do: kept?(state, name, :persist)

  # A snapshot holds what persistence holds, less what is declared `snapshot: false`. The
  # standard sources and the per-cell ones are held by both.
  defp kept?(state, name, kind) do
    case Map.fetch(state.declared, name) do
      {:ok, source} -> source.persist and (kind == :persist or source.snapshot)
      # A preference is the viewer's own: persisted, never in a snapshot (spec/03 §1.7.3).
      :error -> kind == :persist or name not in Macaw.State.Preferences.names()
    end
  end

  defp refusal(:persist), do: :not_persisted
  defp refusal(:snapshot), do: :not_snapshotted

  defp shape(state, name) do
    case Map.fetch(state.declared, name) do
      {:ok, source} -> source
      :error when name in ["shortcuts", "theme", "units", "zone"] -> {:preference, name}
      :error -> State.standard_type(name)
    end
  end

  defp type(state, name) do
    case shape(state, name) do
      %{multi: true, type: type} -> {:list, type}
      {:preference, "shortcuts"} -> :shortcuts
      {:preference, "units"} -> :units
      {:preference, "zone"} -> :zone
      {:preference, "theme"} -> :name
      %{type: type} -> type
      standard -> standard
    end
  end
end
