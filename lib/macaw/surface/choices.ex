defmodule Macaw.Surface.Choices do
  @moduledoc false
  # What a control cell is handed (spec/05 §6.7, `Macaw.Control`): each of its choices'
  # options, the state's current legal values, and, rendering `:socketless` with the
  # host's links (spec/03 §3.3), the GET form that writes them into the URL.
  #
  # A choice's options are its state's closed `values` in their order, its `values_from`
  # values from the env's `legal:` in their order, or the registry's themes by name for the
  # `theme` preference. Each option is its value and its text as persistence writes it
  # (spec/03 §3.2), so a GET form's field is the parameter `restore/3` reads back. A
  # `values_from` state the env gives no legal values for has no options: nothing can be
  # offered that wasn't checked (spec/07 §2.2), so the cell draws `loading`.

  alias Macaw.State
  alias Macaw.State.Persistence.Url
  alias Macaw.State.Text
  alias Macaw.Surface.Validated

  @doc false
  # The control's settings with its choices and its form put in, and the drawn state it
  # renders in: `drawn` as fetched, or `:loading` while a choice has no options.
  @spec settings(Validated.t(), map(), map(), keyword(), State.t(), atom()) :: {map(), atom()}
  def settings(validated, cell, settings, env, state, drawn) do
    legal = Keyword.get(env, :legal, %{})
    choices = Enum.map(cell.choices, &choice(validated, &1, state, legal))

    settings =
      settings
      |> Map.put("choices", choices)
      |> Map.put("form", form(validated, cell.choices, state, env))

    drawn =
      if drawn == :live and Enum.any?(choices, &(&1["options"] == nil)),
        do: :loading,
        else: drawn

    {settings, drawn}
  end

  defp choice(validated, %{key: key, state: name}, state, legal) do
    shape = shape(validated, name)

    %{
      "key" => key,
      "state" => name,
      "field" => field(validated, name),
      "current" => Map.get(state.values, name),
      "options" => options(validated, name, shape, own(state, shape, legal, name))
    }
  end

  defp options(validated, name, shape, legal) do
    case values(validated, name, shape, legal) do
      nil -> nil
      values -> Enum.map(values, &%{"value" => &1, "text" => text(shape, &1)})
    end
  end

  defp values(validated, _name, {:preference, "theme"}, _legal),
    do: validated.themes |> Map.keys() |> Enum.sort()

  defp values(_validated, _name, %{values: [_ | _] = values}, _legal), do: values

  defp values(_validated, name, %{values_from: from}, legal) when from != nil do
    case Map.fetch(legal, name) do
      {:ok, set} -> set |> MapSet.to_list() |> Enum.sort()
      :error -> nil
    end
  end

  # The legal values with the visitor's own: a `values_from` state of a source the visitor
  # has added rows to offers their values too (spec/13 §3.4), as `apply/3` takes them.
  defp own(%State{overlays: overlays}, %{values_from: from}, legal, name)
       when from != nil and map_size(overlays) > 0 do
    [source, field] = String.split(from, ".")

    with {:ok, overlay} <- Map.fetch(overlays, source),
         {:ok, set} <- Map.fetch(legal, name) do
      Map.put(legal, name, MapSet.union(as_set(set), Macaw.Overlay.values(overlay, field)))
    else
      :error -> legal
    end
  end

  defp own(_state, _shape, legal, _name), do: legal

  defp as_set(%MapSet{} = set), do: set
  defp as_set(list) when is_list(list), do: MapSet.new(list, &Macaw.Surface.Legal.spelled/1)

  defp shape(validated, name) do
    case Map.fetch(validated.state, name) do
      {:ok, source} -> source
      :error -> {:preference, name}
    end
  end

  # A value's text as persistence writes it; a value with none (a theme color, never a
  # choice's) is its spelling.
  defp text(shape, value) do
    case Text.write(shape, value) do
      {:ok, text} when is_binary(text) -> text
      _no_text -> to_string(value)
    end
  end

  # The URL parameter a state is written under, as `Url` nests it: `<surface>[<state>]`.
  defp field(validated, name), do: validated.surface.name <> "[" <> name <> "]"

  # The GET form: socketless with the host's links, the page's address and the visit's
  # params with the current state written in, less the control's own fields, which its
  # selects write. `nil` in any other mode, or with no links.
  defp form(validated, choices, state, env) do
    with :socketless <- env[:mode],
         [_ | _] = links <- env[:links] do
      to = Keyword.fetch!(links, :to)
      params = state |> State.persist(Url, Keyword.get(links, :params, %{})) |> Map.new()
      own = for %{state: name} <- choices, do: name
      surface = validated.surface.name

      params =
        case Map.fetch(params, surface) do
          {:ok, %{} = values} ->
            case Map.drop(values, own) do
              empty when empty == %{} -> Map.delete(params, surface)
              kept -> Map.put(params, surface, kept)
            end

          _other ->
            params
        end

      %{"action" => action(to.(%{})), "hidden" => pairs(params)}
    else
      _no_form -> nil
    end
  end

  # A GET form's submission replaces the action's query, so the action is its path.
  defp action(href) when is_binary(href), do: href |> String.split("?", parts: 2) |> hd()

  # Nested params as the `{name, text}` pairs a query writes them in, `a[b][c]`, in name
  # order, as `Plug.Conn.Query` encodes them. A value is text, as the URL carries it.
  defp pairs(params),
    do: params |> Enum.sort() |> Enum.flat_map(&pairs(to_string(elem(&1, 0)), elem(&1, 1)))

  defp pairs(name, %{} = map) when not is_struct(map),
    do:
      map
      |> Enum.sort()
      |> Enum.flat_map(fn {key, value} -> pairs(name <> "[" <> to_string(key) <> "]", value) end)

  defp pairs(name, list) when is_list(list), do: Enum.flat_map(list, &pairs(name <> "[]", &1))
  defp pairs(name, value), do: [{name, to_string(value)}]
end
