defmodule Macaw.Surface.Colors do
  @moduledoc false
  # A surface's colors for a field's values (spec/06 §3.1, #479, #482): `%{field => %{value
  # => color}}`, the colors its design wants for particular fields, a team's or a
  # platform's. Data holds no color (dco-tek/macaw/macaw_data#446), so the design declares
  # them, and every cell's render context carries them (`Macaw.Component.Context`'s
  # `colors`, dco-tek/macaw/macaw_component#101), so the Frame, its Legend and the
  # built-ins color a value alike: these first, then its `status` role, then its position.
  #
  # A field and a value are names, held by their spelling: an atom as its string. Each
  # color is a color value (`Macaw.ColorType.color?/1`), never a string. Every fault at
  # once: `{[:colors], {:type, :map}}`, `{[:colors, field], {:type, :name}}` for a field
  # that is no name, `{[:colors, field], {:type, :map}}` for its values that are no map,
  # `{[:colors, field, value], {:type, :name}}` for a value that is no name, and
  # `{[:colors, field, value], {:type, :color}}` for a color that is none.

  alias Macaw.ColorType
  alias Macaw.Layers.Names

  @doc false
  @spec new(term()) :: {%{String.t() => %{String.t() => term()}}, [{list(), term()}]}
  def new(%{} = colors) when not is_struct(colors) do
    Enum.reduce(colors, {%{}, []}, fn {field, values}, {acc, faults} ->
      spelled = Names.name(field)

      cond do
        not name?(spelled) ->
          {acc, faults ++ [{[:colors, field], {:type, :name}}]}

        not (is_map(values) and not is_struct(values)) ->
          {acc, faults ++ [{[:colors, spelled], {:type, :map}}]}

        true ->
          {read, more} = values(spelled, values)
          {Map.put(acc, spelled, read), faults ++ more}
      end
    end)
  end

  def new(_other), do: {%{}, [{[:colors], {:type, :map}}]}

  defp values(field, values) do
    Enum.reduce(values, {%{}, []}, fn {value, color}, {acc, faults} ->
      spelled = Names.name(value)

      cond do
        not name?(spelled) ->
          {acc, faults ++ [{[:colors, field, value], {:type, :name}}]}

        not ColorType.color?(color) ->
          {acc, faults ++ [{[:colors, field, spelled], {:type, :color}}]}

        true ->
          {Map.put(acc, spelled, color), faults}
      end
    end)
  end

  defp name?(name), do: is_binary(name) and name != ""
end
