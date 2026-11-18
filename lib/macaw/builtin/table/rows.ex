defmodule Macaw.Builtin.Table.Rows do
  @moduledoc """
  The built-in table's render as keyed parts (spec/05 §6.1, #434): its `head` (a capped
  or stale notice, the caption, the header and the opening `<tbody>`), its `rows` in the
  order drawn, each `{key, markup}`, and its `tail`.

  It is safe HTML (`Phoenix.HTML.Safe`): flattened, it is the head, each row's markup and
  the tail, the table's bytes in every mode, so a runtime that places a render whole
  places this one as it did before. A runtime that places rows by key (macaw_live's keyed
  comprehension) reads `rows`, so a change re-sends only the rows whose markup changed and
  a re-sort moves rows rather than drawing them again.

  **A row's key** is unique within the render: its identity's spelling (a binary, what its
  id spells), or, for a row with no identity field, no identity, or an identity an earlier
  row in the render already has, its position in the delivery (an integer).
  """

  @enforce_keys [:head, :rows, :tail]
  defstruct [:head, :rows, :tail]

  @typedoc "A row's key: its identity's spelling, else its position in the delivery."
  @type key() :: String.t() | non_neg_integer()

  @type t() :: %__MODULE__{head: iodata(), rows: [{key(), iodata()}], tail: iodata()}

  @doc "The keyed parts flattened: the head, each row's markup in order, the tail."
  @spec to_iodata(t()) :: iodata()
  def to_iodata(%__MODULE__{head: head, rows: rows, tail: tail}),
    do: [head, markup(rows), tail]

  defp markup([]), do: []
  defp markup([{_key, row} | rest]), do: [row | markup(rest)]

  defimpl Phoenix.HTML.Safe do
    def to_iodata(rows), do: Macaw.Builtin.Table.Rows.to_iodata(rows)
  end
end
