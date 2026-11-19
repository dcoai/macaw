defmodule Macaw.Test.Reader do
  @moduledoc false
  # A source manager's reader for tests (`Macaw.Surface.Reader`, #443), over the same
  # sources a test fetches directly: a window is the source's own answer to the request,
  # and a field's distinct values are its delivery's present values, spelled. Each call is
  # reported to `notify` when given, so a test counts them; `window:` or `distinct:` given
  # answer that instead.
  @behaviour Macaw.Surface.Reader

  alias Macaw.Data.{Delivery, Source}
  alias Macaw.Surface.Reader

  defstruct sources: %{}, notify: nil, window: nil, distinct: nil

  @impl true
  def window(%__MODULE__{} = reader, source, request) do
    if reader.notify, do: send(reader.notify, {:window, source, request})
    reader.window || answer(reader.sources, source, request)
  end

  @impl true
  def distinct(%__MODULE__{} = reader, source, field, request) do
    if reader.notify, do: send(reader.notify, {:distinct, source, field, request})

    reader.distinct ||
      case answer(reader.sources, source, request) do
        {:ok, %Delivery{} = delivery} ->
          {:ok,
           for(
             row <- Delivery.rows!(delivery),
             (value = row[field]) != nil,
             into: MapSet.new(),
             do: Reader.spelled(value)
           )}

        {:error, reason} ->
          {:error, reason}
      end
  end

  defp answer(sources, name, request) do
    {struct, context} = Map.fetch!(sources, name)
    {:ok, description} = Source.describe(struct, context)
    Source.fetch(struct, description, request)
  end
end
