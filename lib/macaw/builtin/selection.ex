defmodule Macaw.Builtin.Selection do
  @moduledoc false
  # The selection a row-reading built-in draws (spec/03 §1.7, §1.7.7; macaw_component
  # 02 §2): the core hands a `:pure` cell whose sources declare identity fields the
  # selection in its context, and each row that holds it, by `Context.selected?/2`, is
  # drawn `:selected` and every other `:muted`. With nothing selected nothing is read and
  # nothing is drawn, so a render is byte for byte as it was.
  #
  # Rows are read from the delivery's packed table (#381): only the columns the selection
  # names are read, each once, and a row is matched on a map of those fields alone, never
  # on the whole row.

  alias Macaw.Builtin.{Columns, Text}
  alias Macaw.Component.Context
  alias Macaw.Data.Table

  @typedoc "The selection a render draws: `nil` for none, else the context and its columns."
  @type t :: nil | {Context.t(), [{String.t(), Columns.t()}]}

  @typedoc "How a row is drawn: `nil` with nothing selected."
  @type mark :: nil | :selected | :muted

  @doc false
  # The columns the context's selection names, read once from the table; `nil` with no
  # selection, so nothing is read.
  @spec read(Context.t(), Table.t()) :: t()
  def read(%Context{selection: nil}, _table), do: nil

  def read(%Context{selection: entries} = context, %Table{} = table) do
    fields = for %{fields: fields} <- entries, field <- fields, uniq: true, do: field
    {context, Enum.map(fields, &{&1, Columns.read(table, &1, fn v -> term(v) end)})}
  end

  @doc false
  # How the row at index `i` is drawn.
  @spec at(t(), non_neg_integer()) :: mark()
  def at(nil, _i), do: nil

  def at({context, columns}, i) do
    if Context.selected?(context, :maps.from_list(fields_at(columns, i))),
      do: :selected,
      else: :muted
  end

  # The row's selection fields, its values already as the selection holds them.
  defp fields_at([], _i), do: []

  defp fields_at([{field, column} | rest], i),
    do: [{field, Columns.at(column, i)} | fields_at(rest, i)]

  @doc false
  # How a row given whole is drawn.
  @spec row(Context.t(), map()) :: mark()
  def row(%Context{selection: nil}, _row), do: nil

  def row(%Context{} = context, row) do
    if Context.selected?(context, Map.new(row, fn {field, v} -> {field, term(v)} end)),
      do: :selected,
      else: :muted
  end

  @doc false
  # The class a mark adds to an element's own, after a space; none for no mark.
  @spec class(mark()) :: iodata()
  def class(nil), do: []
  def class(:selected), do: " mw-selected"
  def class(:muted), do: " mw-muted"

  @doc false
  # The attributes a mark gives an element with no class of its own: its class, and on the
  # selected one `aria-current`, so the selection is never told by its look alone.
  @spec attributes(mark()) :: iodata()
  def attributes(nil), do: []
  def attributes(:selected), do: ~s( class="mw-selected" aria-current="true")
  def attributes(:muted), do: ~s( class="mw-muted")

  @doc false
  # What a mark adds after an element's own attributes when it has a class: `aria-current`
  # on the selected one.
  @spec current(mark()) :: iodata()
  def current(:selected), do: ~s( aria-current="true")
  def current(_mark), do: []

  # A value as the selection holds it (#292): the term an event's identity carries, so a
  # selection a built-in wrote matches the row it came from. A string, a number, a boolean
  # or a `DateTime` is as it is; any other, an atom among them, its spelling.
  defp term(value)
       when is_binary(value) or is_number(value) or is_boolean(value) or is_nil(value) or
              is_struct(value, DateTime),
       do: value

  defp term(value), do: Text.value(value)
end
