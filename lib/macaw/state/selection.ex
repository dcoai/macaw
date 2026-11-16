defmodule Macaw.State.Selection do
  @moduledoc false
  # The standard `selection` through the surface's links (spec/03 §1.7, §7): written in
  # canonical names, so a pick on `svc = "api"` writes `service = "api"`, and handed to a
  # cell in its own fields, in the shape macaw_frame 05 §7.1 reads,
  # `nil | [%{fields: [field], value: value}]`.

  alias Macaw.Surface.Links

  @doc false
  # An identity in canonical names: each field through its link. Two fields of one
  # canonical name with different values are no identity, `:error`; a scalar is as it is.
  @spec canonical(%{String.t() => String.t()}, term()) :: {:ok, term()} | :error
  def canonical(links, %{} = identity) when links != %{} and not is_struct(identity) do
    Enum.reduce_while(identity, {:ok, %{}}, fn {field, value}, {:ok, acc} ->
      name = Links.canonical(links, Macaw.Layers.Names.name(field))

      case Map.fetch(acc, name) do
        {:ok, ^value} -> {:cont, {:ok, acc}}
        {:ok, _other} -> {:halt, :error}
        :error -> {:cont, {:ok, Map.put(acc, name, value)}}
      end
    end)
  end

  def canonical(_links, identity), do: {:ok, identity}

  @doc false
  # The selection in a cell's fields, by the cell's identity fields grouped by canonical
  # name: one entry per field of the identity, in name order, each with the cell's fields
  # that link to it and the value. `nil` when nothing is selected, and when the cell has no
  # field for some field of the identity, since none of its rows can hold it; a scalar
  # selection names no field, so it is one entry over the cell's fields of its one
  # canonical name, and `nil` for a cell of several.
  @spec handed(%{String.t() => [String.t(), ...]}, term()) ::
          nil | [%{fields: [String.t(), ...], value: term()}]
  def handed(_fields, nil), do: nil

  def handed(fields, %{} = selection) when not is_struct(selection) do
    entries =
      for {name, value} <- Enum.sort(selection),
          do: %{fields: Map.get(fields, name, []), value: value}

    if Enum.any?(entries, &(&1.fields == [])), do: nil, else: entries
  end

  def handed(fields, scalar) do
    case Map.values(fields) do
      [one] -> [%{fields: one, value: scalar}]
      _none_or_several -> nil
    end
  end
end
