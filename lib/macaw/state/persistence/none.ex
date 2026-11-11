defmodule Macaw.State.Persistence.None do
  @moduledoc """
  No persistence, the default (spec/03 §3): nothing is stored and nothing loads, so a
  reload starts every state source at its initial value and nothing reaches a URL.
  """

  @behaviour Macaw.State.Persistence

  @impl true
  def load(_carrier, _key), do: %{}

  @impl true
  def store(carrier, _key, _values), do: carrier
end
