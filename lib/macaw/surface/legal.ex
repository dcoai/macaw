defmodule Macaw.Surface.Legal do
  @moduledoc false
  # The request-time check's reading (spec/07 §2.2): the current values of one field of
  # one of the host's sources, read through the source with the request's viewer, for a
  # page param's or a state's `values_from`. A field whose schema declares its values
  # answers them without a fetch; any other is fetched once, bounded as a slot's fetch is,
  # and its column's distinct values are the legal ones, or, given a `manager:`
  # (`Macaw.Surface.Reader`, #443), read as its distinct values through it. Every failure
  # is a value. The values are a set, each spelled once here, so a check of a value is a
  # membership test, never a walk of them (#413), and one call reads each `{source,
  # field}` once.

  alias Macaw.Data.{Bounded, Delivery, Schema, Source, Table}
  alias Macaw.Data.Source.Request
  alias Macaw.Surface.{Reader, Sources}

  @keys [:sources, :now, :viewer, :timeout, :manager]

  # The states every surface has undeclared, the standard ones and the viewer's
  # preferences (spec/03 §1.2, §1.7.3): an action may write one, and none declares
  # `values_from`.
  @undeclared Macaw.State.standard() ++ Macaw.State.preferences()

  @doc false
  # `Macaw.Surface.legal/3`: the named `values_from` states' current values, each named
  # state looked up by name and each `{source, field}` among them read once, so the cost
  # is the named sources', never the surface's other states'. The env's faults and the
  # options' come at once.
  @spec legal(Macaw.Surface.Validated.t(), term(), term()) ::
          {:ok, %{String.t() => MapSet.t()}} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def legal(%Macaw.Surface.Validated{state: state}, env, options) do
    case {env(env), names(state, options)} do
      {{:ok, env}, {:ok, names}} -> read_named(state, names, env)
      {env, names} -> {:error, Macaw.Layers.Fault.sort(faults(env) ++ faults(names))}
    end
  end

  defp faults({:ok, _value}), do: []
  defp faults({:error, faults}), do: faults

  # The names the options ask for, each a state of the surface, every state's by default.
  defp names(state, options) when is_list(options) do
    if Keyword.keyword?(options) do
      unknown = for {key, _value} <- options, key != :names, do: {[key], :unknown_key}

      case unknown ++ Macaw.Surface.Env.duplicate_faults(options) ++ known(state, options) do
        [] -> {:ok, Keyword.get_lazy(options, :names, fn -> Map.keys(state) end)}
        faults -> {:error, faults}
      end
    else
      {:error, [{[], {:type, :keyword}}]}
    end
  end

  defp names(_state, _options), do: {:error, [{[], {:type, :keyword}}]}

  defp known(state, options) do
    case Keyword.fetch(options, :names) do
      :error ->
        []

      {:ok, names} when is_list(names) ->
        for name <- Enum.uniq(names),
            not is_map_key(state, name),
            name not in @undeclared,
            do: {[:names], {:unknown_state, name}}

      {:ok, _other} ->
        [{[:names], {:type, :list}}]
    end
  end

  defp read_named(state, names, env) do
    froms =
      for name <- Enum.uniq(names),
          {:ok, %{values_from: from}} <- [Map.fetch(state, name)],
          from != nil do
        [source, field] = String.split(from, ".")
        {name, {source, field}}
      end

    read = read(Enum.map(froms, &elem(&1, 1)), env)

    {legal, faults} =
      Enum.reduce(froms, {%{}, []}, fn {name, from}, {legal, faults} ->
        case Map.fetch!(read, from) do
          {:ok, values} -> {Map.put(legal, name, values), faults}
          {:error, reason} -> {legal, [{[:state, name, :values_from], reason} | faults]}
        end
      end)

    if faults == [], do: {:ok, legal}, else: {:error, Macaw.Layers.Fault.sort(faults)}
  end

  @doc false
  # The env a check reads: `sources:` and `now:` required, `viewer:` (`nil`, anonymous),
  # `timeout:` (5 seconds) and `manager:` (`nil`, none) optional. `{:ok, env}` with the
  # defaults filled in, or every fault at once, by key.
  @spec env(term()) :: {:ok, keyword()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def env(env) when is_list(env) do
    if Keyword.keyword?(env) do
      unknown = for {key, _value} <- env, key not in @keys, do: {[key], :unknown_key}

      faults =
        unknown ++
          Macaw.Surface.Env.duplicate_faults(env) ++
          required(env, :sources, &(is_map(&1) and not is_struct(&1)), {:type, :map}) ++
          required(env, :now, &match?(%DateTime{}, &1), {:type, :time}) ++
          optional(env, :timeout, &(is_integer(&1) and &1 >= 0), {:type, :non_neg_integer}) ++
          Reader.faults(Keyword.fetch(env, :manager))

      case Macaw.Layers.Fault.sort(faults) do
        [] -> {:ok, Keyword.merge([viewer: nil, timeout: 5_000, manager: nil], env)}
        faults -> {:error, faults}
      end
    else
      {:error, [{[], {:type, :keyword}}]}
    end
  end

  def env(_other), do: {:error, [{[], {:type, :keyword}}]}

  defp required(env, key, good?, reason) do
    case Keyword.fetch(env, key) do
      :error -> [{[key], :required}]
      {:ok, value} -> if good?.(value), do: [], else: [{[key], reason}]
    end
  end

  defp optional(env, key, good?, reason) do
    case Keyword.fetch(env, key) do
      :error -> []
      {:ok, value} -> if good?.(value), do: [], else: [{[key], reason}]
    end
  end

  @doc false
  # Each `{source, field}` of `froms` read once, as `values/4` reads it, by `{source,
  # field}`; `env` as `env/1` answered it.
  @spec read([{String.t(), String.t()}], keyword()) ::
          %{{String.t(), String.t()} => {:ok, MapSet.t()} | {:error, term()}}
  def read(froms, env) do
    froms
    |> Enum.uniq()
    |> Map.new(fn {source, field} = from ->
      {from, values(env[:sources], source, field, env)}
    end)
  end

  @doc false
  # A field's current values: `{:ok, values}`, a set, a category's by spelling, or
  # `{:error, reason}`: a source the host doesn't give, `{:unknown_source, name}`; one it
  # gives malformed, `{:bad_source, name}`; a field the source doesn't describe,
  # `{:unknown_field, field}`; a source that can't answer now, `{:unavailable, why}`.
  @spec values(map(), String.t(), String.t(), keyword()) ::
          {:ok, MapSet.t()} | {:error, term()}
  def values(sources, source, field, env) do
    with {:entry, {:ok, struct, context}} <- {:entry, Sources.entry(sources, source)},
         {:describe, {:ok, description}} <- {:describe, Source.describe(struct, context)},
         {:field, true} <- {:field, Map.has_key?(description.schema.fields, field)} do
      case Schema.values(description.schema, field) do
        nil -> read(struct, description, source, field, env)
        values -> {:ok, MapSet.new(values, &spelled/1)}
      end
    else
      {:entry, :unknown} -> {:error, {:unknown_source, source}}
      {:entry, :malformed} -> {:error, {:bad_source, source}}
      {:describe, {:error, reason}} -> {:error, {:unavailable, {:describe, reason}}}
      {:field, false} -> {:error, {:unknown_field, field}}
    end
  end

  defp read(struct, description, source, field, env) do
    {:ok, request} = Request.new(now: env[:now], viewer: env[:viewer])

    case Keyword.get(env, :manager) do
      nil -> fetched(struct, description, request, field, env)
      {module, arg} -> distinct(module.distinct(arg, source, field, request))
    end
  end

  # A reader's distinct values, its answer judged: a set as it is, spelled by the reader.
  defp distinct({:ok, %MapSet{}} = answer), do: answer
  defp distinct({:error, reason}), do: {:error, {:unavailable, reason}}
  defp distinct(_other), do: {:error, {:unavailable, :answer}}

  defp fetched(struct, description, request, field, env) do
    case Bounded.run(fn -> Source.fetch(struct, description, request) end,
           timeout: env[:timeout]
         ) do
      {:ok, {:ok, %Delivery{} = delivery}, _spent} ->
        case Delivery.table(delivery) do
          {:ok, table} -> {:ok, column(table, field)}
          {:error, _faults} -> {:error, {:unavailable, :delivery}}
        end

      {:ok, {:error, reason}, _spent} ->
        {:error, {:unavailable, reason}}

      {:ok, _other, _spent} ->
        {:error, {:unavailable, :answer}}

      {:down, _reason} ->
        {:error, {:unavailable, :down}}

      :hung ->
        {:error, {:unavailable, :timeout}}
    end
  end

  # The column's present values, each spelled once into the set, with no list of them.
  defp column(table, field) do
    type = Table.column_type(table, field)

    Table.fold_column(table, field, MapSet.new(), fn
      nil, set -> set
      value, set -> MapSet.put(set, spelled(Table.at_edge(type, value)))
    end) || MapSet.new()
  end

  @doc false
  # A value as a check compares it: an atom naming a category by its spelling.
  @spec spelled(term()) :: term()
  defdelegate spelled(value), to: Reader
end
