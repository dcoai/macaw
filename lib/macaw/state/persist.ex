defmodule Macaw.State.Persist do
  @moduledoc false
  # A state persisted and restored through a host's persistence (spec/03 §3): what is
  # written (each persisted source whose value isn't its initial one, as text), and what
  # is read back (each value judged as `apply/2` judges it, and dropped by path when it
  # can't be used).

  alias Macaw.State
  alias Macaw.State.{Apply, Bound, Text}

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

    persistence.store(carrier, state.surface, values)
  end

  @doc false
  @spec restore(State.t(), module(), term()) :: {:ok, State.t(), [term()]}
  def restore(%State{} = state, persistence, carrier) do
    case persistence.load(carrier, state.surface) do
      %{} = loaded when not is_struct(loaded) ->
        {values, dropped} =
          loaded |> Enum.sort() |> Enum.reduce({state.values, []}, &restored(state, &1, &2))

        {:ok, %{state | values: values}, Enum.reverse(dropped)}

      _other ->
        {:ok, state, [{[:state], {:type, :map}}]}
    end
  end

  # One stored value: read by its source's shape, judged as apply/2 judges it, and judged
  # by any request param it is bound into; any failure drops it, reported at its path.
  defp restored(state, {name, text}, {values, dropped}) do
    at = [:state, name]

    with {:known, true} <- {:known, is_binary(name) and Map.has_key?(state.values, name)},
         {:persisted, true} <- {:persisted, persisted?(state, name)},
         {:read, {:ok, value}} <- {:read, Text.read(shape(state, name), text, state.selection)},
         {:judge, {:ok, judged}} <- {:judge, Apply.judge(state, name, value)},
         next = Map.put(values, name, judged),
         {:params, []} <- {:params, Bound.param_faults(state.params, next, [name])} do
      {next, dropped}
    else
      {:known, false} -> {values, [{at, {:unknown_state, name}} | dropped]}
      {:persisted, false} -> {values, [{at, :not_persisted} | dropped]}
      {:read, :error} -> {values, [{at, {:type, type(state, name)}} | dropped]}
      {:judge, {:error, reason}} -> {values, [{at, reason} | dropped]}
      {:params, faults} -> {values, Enum.reverse(faults) ++ dropped}
    end
  end

  defp persisted?(state, name) do
    case Map.fetch(state.declared, name) do
      {:ok, source} -> source.persist
      :error -> true
    end
  end

  defp shape(state, name) do
    case Map.fetch(state.declared, name) do
      {:ok, source} -> source
      :error -> State.standard_type(name)
    end
  end

  defp type(state, name) do
    case shape(state, name) do
      %{type: type} -> type
      standard -> standard
    end
  end
end
