defmodule Macaw.State.Snapshot do
  @moduledoc """
  A state snapshot (spec/03 §4): the current value of every state source of a surface that
  persists and isn't declared `snapshot: false`, in the shape of a record's state events
  (spec/08), each a state and its value, with no instance, time, initiator or identity.
  It carries no identity of whoever took it, so it restores for whoever restores it.

  Each value is its text, as persistence writes it (spec/03 §3.2), so a snapshot is plain
  data: strings, and maps of strings, that a host saves as it likes, alone or in a bundle.
  `Macaw.State.snapshot/1` takes one and `Macaw.State.restore_snapshot/2` restores it,
  judging each value as untrusted input.
  """

  @enforce_keys [:surface, :states]
  defstruct [:surface, :states]

  @typedoc "One state's value: its name and its text."
  @type entry :: %{state: String.t(), value: String.t() | %{String.t() => String.t()}}

  @type t :: %__MODULE__{surface: String.t(), states: [entry()]}
end
