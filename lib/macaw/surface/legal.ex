defmodule Macaw.Surface.Legal do
  @moduledoc false
  # The request-time check's reading (spec/07 §2.2): the current values of one field of
  # one of the host's sources, read through the source with the request's viewer, for a
  # page param's or a state's `values_from`. A field whose schema declares its values
  # answers them without a fetch; any other is fetched once, bounded as a slot's fetch is,
  # and its column's distinct values are the legal ones. Every failure is a value. The
  # values are a set, each spelled once here, so a check of a value is a membership test,
  # never a walk of them (#413).

  alias Macaw.Data.{Bounded, Delivery, Schema, Source, Table}
  alias Macaw.Data.Source.Request
  alias Macaw.Surface.Sources

  @keys [:sources, :now, :viewer, :timeout]

  @doc false
  # The env a check reads: `sources:` and `now:` required, `viewer:` (`nil`, anonymous)
  # and `timeout:` (5 seconds) optional. `{:ok, env}` with the defaults filled in, or every
  # fault at once, by key.
  @spec env(term()) :: {:ok, keyword()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def env(env) when is_list(env) do
    if Keyword.keyword?(env) do
      unknown = for {key, _value} <- env, key not in @keys, do: {[key], :unknown_key}

      faults =
        unknown ++
          Macaw.Surface.Env.duplicate_faults(env) ++
          required(env, :sources, &(is_map(&1) and not is_struct(&1)), {:type, :map}) ++
          required(env, :now, &match?(%DateTime{}, &1), {:type, :time}) ++
          optional(env, :timeout, &(is_integer(&1) and &1 >= 0), {:type, :non_neg_integer})

      case Macaw.Layers.Fault.sort(faults) do
        [] -> {:ok, Keyword.merge([viewer: nil, timeout: 5_000], env)}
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
        nil -> fetched(struct, description, field, env)
        values -> {:ok, MapSet.new(values, &spelled/1)}
      end
    else
      {:entry, :unknown} -> {:error, {:unknown_source, source}}
      {:entry, :malformed} -> {:error, {:bad_source, source}}
      {:describe, {:error, reason}} -> {:error, {:unavailable, {:describe, reason}}}
      {:field, false} -> {:error, {:unknown_field, field}}
    end
  end

  defp fetched(struct, description, field, env) do
    {:ok, request} = Request.new(now: env[:now], viewer: env[:viewer])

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
  def spelled(value) when is_atom(value) and value not in [nil, true, false],
    do: Atom.to_string(value)

  def spelled(value), do: value
end
