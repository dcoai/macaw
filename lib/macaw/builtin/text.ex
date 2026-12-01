defmodule Macaw.Builtin.Text do
  @moduledoc """
  The words the built-in components head a field's value with (spec/05 §6): its label
  from the source's schema, and its unit as a reader writes it.

  A schema posts a unit as its UCUM code (`Cel`, `[mi_i]/h`, `{request}/s`), the machine's
  spelling, chosen so units convert exactly. A reader sees its display symbol, with its
  annotations (`°C`, `mi/h`, `request/s`): `Macaw.Units.Unit.symbol/2` with
  `annotations: true`, since without them `{request}/s` would read `/s` and say less
  than the code. A code with no symbol is shown as it is.
  """

  alias Macaw.Component.Context
  alias Macaw.Data.Schema
  alias Macaw.Layers.Color
  alias Macaw.Units.Unit

  # A role becomes a class only when it spells one; any other word is drawn neutral.
  @role ~r/\A[a-z][a-z0-9_-]*\z/

  @doc """
  The unit `field` of `slot` is shown in: its code's display symbol, the code itself when
  it has none, or `nil` for a field without a unit.
  """
  @spec unit(Context.t(), String.t(), String.t()) :: String.t() | nil
  def unit(%Context{} = context, slot, field) do
    case Context.unit(context, slot, field) do
      nil -> nil
      code -> symbol(code)
    end
  end

  @doc """
  The display symbol of a UCUM `code`, annotations kept, or the code itself when
  `Macaw.Units.Unit.symbol/2` gives none.
  """
  @spec symbol(String.t()) :: String.t()
  def symbol(code) when is_binary(code) do
    case Unit.symbol(code, annotations: true) do
      {:ok, symbol} -> symbol
      {:error, _reason} -> code
    end
  end

  @doc """
  The role `field`'s schema gives a state (macaw_data spec/01 §1.6): a theme's word, `neutral`
  for a state with none, for no state, for no schema, and for a word that spells no class. A
  theme's own word is kept, as a class it may style. It is `roles/2` of the schema and field
  asked of the state.
  """
  @spec role(Schema.t() | nil, String.t(), term()) :: String.t()
  def role(schema, field, state), do: roles(schema, field).(state)

  @doc """
  `role/3` of `field` as a function of the state, its roles read from the schema and judged
  once, so a component drawing many states builds them once per render (#408), not once
  per state.
  """
  @spec roles(Schema.t() | nil, String.t()) :: (term() -> String.t())
  def roles(%Schema{} = schema, field) do
    roles =
      case Schema.fetch(schema, field, :status) do
        {:ok, %{} = roles} ->
          for {spelled, role} <- roles,
              is_binary(role) and Regex.match?(@role, role),
              into: %{},
              do: {spelled, role}

        _none ->
          %{}
      end

    fn
      nil -> "neutral"
      state -> Map.get(roles, value(state), "neutral")
    end
  end

  def roles(nil, _field), do: fn _state -> "neutral" end

  @doc """
  A state's words, so color is never the only cue: its display name from the schema, else
  its spelling, and an en dash for no state. It is `words/2` of the schema and field asked
  of the state.
  """
  @spec words(Schema.t() | nil, String.t(), term()) :: String.t()
  def words(schema, field, state), do: words(schema, field).(state)

  @doc """
  `words/3` of `field` as a function of the state, its display names read from the schema
  once, so a component drawing many states reads them once per render (#408).
  """
  @spec words(Schema.t() | nil, String.t()) :: (term() -> String.t())
  def words(schema, field) do
    names = if schema, do: Schema.value_names(schema, field), else: %{}

    fn
      nil -> "–"
      state -> Map.get(names, value(state), value(state))
    end
  end

  @doc """
  A value as a built-in component writes it: a time as ISO 8601, whole seconds without a
  fraction; a point as `lon, lat`; `nil` as nothing. A `:term` column's value (#481):
  a literal color as its CSS text, a theme's color as its name (`{:color, "good"}` is
  `good`), and any other term as Elixir writes it, never a raise.
  """
  @spec value(term()) :: String.t()
  def value(nil), do: ""

  def value(%DateTime{microsecond: {0, _}} = t),
    do: t |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  def value(%DateTime{} = t), do: DateTime.to_iso8601(t)
  def value(%NaiveDateTime{} = t), do: NaiveDateTime.to_iso8601(t)
  def value(%Date{} = d), do: Date.to_iso8601(d)
  def value(%Color{} = color), do: Color.to_css(color)
  def value({:color, name}) when is_binary(name) or is_atom(name), do: to_string(name)
  def value({lon, lat}) when is_number(lon) and is_number(lat), do: "#{lon}, #{lat}"
  def value(value) when is_binary(value), do: value
  def value(value) when is_number(value) or is_atom(value), do: to_string(value)
  def value(value), do: inspect(value)

  @doc """
  The heading of `field` of `slot`: its label (`Macaw.Component.Context.label/3`, the
  field's name without one), then its unit in parentheses when it has one:
  `Request rate (request/s)`.
  """
  @spec heading(Context.t(), String.t(), String.t()) :: String.t()
  def heading(%Context{} = context, slot, field) do
    label = Context.label(context, slot, field)

    case unit(context, slot, field) do
      nil -> label
      unit -> "#{label} (#{unit})"
    end
  end
end
