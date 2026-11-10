defmodule Macaw.State do
  @moduledoc """
  State on a surface (spec/03 §1). This slice holds what the document needs: the event
  paths an action reads (spec/03 §1.3) and the names of the standard state sources
  (§1.2). A surface's state sources are `Macaw.State.Source`s.
  """

  @standard ~w(selection window)

  @doc """
  The five fields of an event an action may read (spec/03 §1.3), each with `:name` where
  the path takes a name: the event's value, an entry of a map value, its identity, a
  field of a map identity, and a field of its row.

      iex> Macaw.State.event_paths()
      [{:event, :value}, {:event, [:value, :name]}, {:event, :identity},
       {:event, [:identity, :name]}, {:event, [:row, :name]}]
  """
  @spec event_paths() :: [{:event, atom() | [atom()]}, ...]
  def event_paths do
    [
      {:event, :value},
      {:event, [:value, :name]},
      {:event, :identity},
      {:event, [:identity, :name]},
      {:event, [:row, :name]}
    ]
  end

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
