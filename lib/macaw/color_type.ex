defmodule Macaw.ColorType do
  @moduledoc false
  # `:color` is macaw's own type (#479, #481): a page param, a template param or a state
  # source may hold a color, which a visitor picks or a document sets. macaw_data holds no
  # color (dco-tek/macaw/macaw_data#446, #447), so its `Macaw.Data.Parameter` has no
  # `:color` type. Here a `:color` parameter is handed to macaw_data as a `:term` one, which
  # takes any value, and each value is checked as a color with `Macaw.Layers.Color`.
  #
  # A color is a color value, as a theme reads one (macaw_layers 04 §1.3): a literal
  # (`%Macaw.Layers.Color{}`), a theme's name or a transform of one (`{:color, "good"}`,
  # `{:alpha, {:color, "bad"}, 0.74}`, `{:ramp, "status", 0.5}`), every name it reads a
  # name a theme may hold. Never a string: CSS text is read into a literal at the edge
  # (`Macaw.State.Text`, `Macaw.State.Wire`).

  alias Macaw.Data.Parameter
  alias Macaw.Layers.Color

  @doc false
  # Whether `term` is a color value whose every theme name is a name a theme may hold.
  @spec color?(term()) :: boolean()
  def color?(term), do: Color.value?(term) and Enum.all?(names(term), &Color.name?/1)

  # The theme names a color value reads, operands included: its colors' and its ramps'.
  defp names({:color, name}), do: [name]
  defp names({:ramp, name, _t}), do: [name]
  defp names({:blend, colors}), do: Enum.flat_map(colors, &names/1)
  defp names({:contrast, c}), do: names(c)
  defp names({_op, c, _t}), do: names(c)
  defp names(_literal_or_slot), do: []

  @doc false
  # A parameter as macaw_data judges it: a `:color` one as `:term`, any other as it is.
  @spec to_data(term()) :: term()
  def to_data(%{type: :color} = parameter), do: %{parameter | type: :term}
  def to_data(parameter), do: parameter

  @doc false
  # Whether `value` is of the type, or the parameter's: a `:color` one by `color?/1`, `nil`
  # where the parameter's default is `nil`, as `Parameter.conforms?/2` reads it; any other
  # by `Parameter.conforms?/2`.
  @spec conforms?(term(), term()) :: boolean()
  def conforms?(%{type: :color, default: nil}, nil), do: true
  def conforms?(%{type: :color}, value), do: color?(value)
  def conforms?(:color, value), do: color?(value)
  def conforms?(type, value), do: Parameter.conforms?(type, value)

  @doc false
  # `Parameter.check/1` of the parameter, a `:color` one's default and values judged as
  # colors: `{[:default], {:type, :color}}`, `{[:values, i], {:type, :color}}`.
  @spec check(term()) :: :ok | {:error, [{list(), term()}, ...]}
  def check(%{type: :color} = parameter) do
    data =
      case Parameter.check(to_data(parameter)) do
        :ok -> []
        {:error, faults} -> faults
      end

    default =
      case Map.get(parameter, :default) do
        nil -> []
        value -> if color?(value), do: [], else: [{[:default], {:type, :color}}]
      end

    values =
      case Map.get(parameter, :values) do
        [_ | _] = values when length(values) >= 0 ->
          for {value, i} <- Enum.with_index(values),
              not color?(value),
              do: {[:values, i], {:type, :color}}

        _none_or_other ->
          []
      end

    case Enum.sort_by(data ++ default ++ values, &elem(&1, 0)) do
      [] -> :ok
      faults -> {:error, faults}
    end
  end

  def check(parameter), do: Parameter.check(parameter)

  @doc false
  # `Parameter.validate/2` of the parameters, each `:color` one's given value judged as a
  # color: `{[name], {:type, :color}}`, sorted with macaw_data's faults.
  @spec validate(map(), map()) :: {:ok, map()} | {:error, [{list(), term()}, ...]}
  def validate(parameters, given) when is_map(parameters) and is_map(given) do
    data = Map.new(parameters, fn {name, parameter} -> {name, to_data(parameter)} end)

    colors =
      for {name, %{type: :color} = parameter} <- parameters,
          {:ok, value} <- [Map.fetch(given, name)],
          not conforms?(parameter, value),
          do: {[name], {:type, :color}}

    case {Parameter.validate(data, given), colors} do
      {{:ok, values}, []} -> {:ok, values}
      {{:ok, _values}, colors} -> {:error, colors}
      {{:error, faults}, colors} -> {:error, Enum.sort_by(faults ++ colors, &elem(&1, 0))}
    end
  end

  def validate(parameters, given), do: Parameter.validate(parameters, given)
end
