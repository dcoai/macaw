defmodule Macaw.Surface.Variables do
  @moduledoc false
  # A surface's variables (spec/03 §1.7.2): each a parameter, as a page param is
  # (`Macaw.Page.Param`), held as a state source of its name. A control writes it through a
  # cell action, and a component reads it through a bound parameter, as any state.

  alias Macaw.State.Source

  @doc false
  # The variables by name, `{variables, faults}`, each fault at `[:variables, name | path]`.
  # A name a state source or a standard source holds is refused, so one name is one state.
  @spec build(term(), map()) :: {%{String.t() => map()}, [Macaw.Layers.Fault.t()]}
  def build(given, state) do
    {variables, faults} = Macaw.Page.Param.build(given, [])
    faults = for {[:params | path], reason} <- faults, do: {[:variables | path], reason}

    clashes =
      for name <- Map.keys(variables),
          reason = clash(name, state),
          reason != nil,
          do: {[:variables, name], reason}

    {Map.drop(variables, for({[:variables, n], _} <- clashes, do: n)), faults ++ clashes}
  end

  defp clash(name, state) do
    cond do
      name in Macaw.State.standard() or name in Macaw.State.preferences() -> {:standard, name}
      Map.has_key?(state, name) -> {:duplicate_state, name}
      true -> nil
    end
  end

  @doc false
  # Each variable as the state source it is held as: its type, values and `values_from`,
  # its default the initial value (`nil` with none), at `:surface` scope.
  @spec sources(%{String.t() => map()}) :: %{String.t() => Source.t()}
  def sources(variables) do
    Map.new(variables, fn {name, parameter} ->
      {:ok, source} =
        Source.new(%{
          type: parameter.type,
          values: Map.get(parameter, :values),
          values_from: Map.get(parameter, :values_from),
          initial: Map.get(parameter, :default)
        })

      {name, source}
    end)
  end
end
