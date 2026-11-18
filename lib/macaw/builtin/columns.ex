defmodule Macaw.Builtin.Columns do
  @moduledoc false
  # A packed table's columns as a built-in reads them for one render (#381): each column it
  # needs folded once from its chunks (`Macaw.Data.Table.fold_column/4`), each value mapped
  # as it is read, into a tuple a row reads by its index. No row map is built and no
  # column list is reversed: the fold puts the last row first, and `at/2` reads from the
  # end. A column the table doesn't have reads `nil` at every row, as a row map's
  # `Map.get/2` read it.

  alias Macaw.Data.Table

  @typedoc "A column read: its last row's index and its values, the last first."
  @type t :: {integer(), tuple() | nil}

  @doc false
  @spec read(Table.t(), String.t()) :: t()
  def read(%Table{} = table, column),
    do: tupled(table, Table.fold_column(table, column, [], &[&1 | &2]))

  @doc false
  @spec read(Table.t(), String.t(), (term() -> term())) :: t()
  def read(%Table{} = table, column, map),
    do: tupled(table, Table.fold_column(table, column, [], &[map.(&1) | &2]))

  defp tupled(table, nil), do: {Table.size(table) - 1, nil}
  defp tupled(table, reversed), do: {Table.size(table) - 1, List.to_tuple(reversed)}

  @doc false
  @spec at(t(), non_neg_integer()) :: term()
  def at({_last, nil}, _i), do: nil
  def at({last, values}, i), do: elem(values, last - i)
end
