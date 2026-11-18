defmodule Macaw.Surface.Defaults do
  @moduledoc false
  # A component's default actions resolved for one cell (spec/03 §1.3, #263): one way for
  # validation, which holds the explicit wiring, and for `Macaw.Surface.expand/2`, which
  # writes it back into the document.
  #
  # Each default action `%{on: event, set: param, value: path}` applies unless the cell
  # binds `param` itself, has an action of its own on `event`, or turns its defaults off
  # with `actions: []`. One that applies gives the cell the state `<cell>.<param>` (the
  # parameter's type and values, its initial value the literal setting, else the
  # parameter's default), the parameter bound to it, and the action setting it.

  alias Macaw.Component
  alias Macaw.State.Source

  @typedoc "What a cell's defaults add: state sources by name, bindings by param, actions."
  @type t :: %{
          state: %{String.t() => Source.t()},
          bound: %{String.t() => String.t()},
          actions: [Macaw.Surface.Cell.action()]
        }

  @none %{state: %{}, bound: %{}, actions: []}

  @doc false
  # `{:ok, defaults}` or the faults of a state a parameter can't be, by path from the cell.
  # `declared` is the surface's declared state: a per-cell name already declared there is
  # the state, as written (it is how `expand/2` writes it).
  # `parameters` are the component's, `Component.parameters/1`'s, when the caller has them
  # (validation reads them once a cell, #418), else read here.
  @spec resolve(
          String.t(),
          Macaw.Surface.Cell.t(),
          module(),
          Component.Declarations.t(),
          map(),
          map() | nil
        ) ::
          {:ok, t()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def resolve(name, cell, module, declarations, declared, parameters \\ nil)

  def resolve(_name, %{actions: []}, _module, _declarations, _declared, _parameters),
    do: {:ok, @none}

  def resolve(name, cell, module, declarations, declared, parameters) do
    own = cell.actions || []
    own_events = MapSet.new(own, & &1.on)
    bound = for {param, {:state, _state}} <- cell.settings, into: MapSet.new(), do: param

    applying =
      for %{on: on, set: param} = action <- declarations.actions,
          not MapSet.member?(own_events, on),
          not MapSet.member?(bound, param),
          do: action

    parameters = parameters || elem(Component.parameters(module), 1)
    params = applying |> Enum.map(& &1.set) |> Enum.uniq()

    {state, faults} =
      Enum.reduce(params, {%{}, []}, fn param, {state, faults} ->
        state_name = state_name(name, param)

        case Map.fetch(declared, state_name) do
          {:ok, _source} ->
            {state, faults}

          :error ->
            case source(Map.fetch!(parameters, param), Map.fetch(cell.settings, param)) do
              {:ok, source} ->
                {Map.put(state, state_name, source), faults}

              {:error, more} ->
                {state, faults ++ for({p, r} <- more, do: {[:settings, param | p], r})}
            end
        end
      end)

    case faults do
      [] ->
        {:ok,
         %{
           state: state,
           bound: Map.new(params, &{&1, state_name(name, &1)}),
           actions: for(a <- applying, do: %{a | set: state_name(name, a.set)})
         }}

      faults ->
        {:error, faults}
    end
  end

  @doc false
  # No defaults: what a cell adds when none apply.
  @spec none() :: t()
  def none, do: @none

  @doc false
  # A per-cell state's name: `<cell>.<param>`.
  @spec state_name(String.t(), String.t()) :: String.t()
  def state_name(cell, param), do: cell <> "." <> param

  # The state a parameter is: its type and values, its initial value the literal setting
  # given, else the parameter's default.
  defp source(parameter, setting) do
    initial =
      case setting do
        {:ok, value} -> value
        :error -> Map.get(parameter, :default)
      end

    attrs = %{type: parameter.type, initial: initial}

    attrs =
      if values = Map.get(parameter, :values), do: Map.put(attrs, :values, values), else: attrs

    Source.new(attrs)
  end
end
