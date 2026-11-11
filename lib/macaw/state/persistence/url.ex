defmodule Macaw.State.Persistence.Url do
  @moduledoc """
  State in the URL (spec/03 §3): the carrier is a params map, as Phoenix decodes a query
  string (`handle_params/3`'s params) and encodes one (a verified route's query, or
  `Plug.Conn.Query.encode/1`), each surface's values nested under its name:

      ?status[table_services.sort]=host&status[table_services.order]=desc

  A link carries the view, so a reload or a shared link restores it. Only state that may
  be seen in a URL belongs here: a host keeps visitor-specific state out of it, or marks a
  source `persist: false`.
  """

  @behaviour Macaw.State.Persistence

  @impl true
  def load(%{} = params, key) when not is_struct(params), do: Map.get(params, key, %{})
  def load(_other, _key), do: %{}

  @impl true
  def store(%{} = params, key, values) when not is_struct(params) and values == %{},
    do: Map.delete(params, key)

  def store(%{} = params, key, values) when not is_struct(params),
    do: Map.put(params, key, values)
end
