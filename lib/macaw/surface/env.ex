defmodule Macaw.Surface.Env do
  @moduledoc false
  # The values an `env` gives, judged one way by fetching and by `show/2` (spec/06 §3.5,
  # §3.7). Only a value that's there is judged: a key left out is its reader's to answer.
  #
  # The ceiling is judged with the rest, though `Finish.ceiling/2` refuses a bad one too
  # (macaw_data#195): this is how `show/2` names it in its fault, and how fetching refuses
  # every bound cell at once, where `Finish.ceiling/2` only ever sees one slot's limit.
  #
  # A key given twice is its fault, `{[key], :duplicate}` (#385): the readers of an env
  # read a key's first entry (`Keyword.get/2`) or its last (`Map.new/1`, as a context is
  # built), so judging one and using the other would pass a value it never judged.

  alias Macaw.Component.Context

  @doc false
  # Each key the env gives more than once, once, in the order first given.
  @spec duplicate_faults(keyword()) :: [{[atom(), ...], :duplicate}]
  def duplicate_faults(env) do
    keys = Keyword.keys(env)
    for key <- Enum.uniq(keys -- Enum.uniq(keys)), do: {[key], :duplicate}
  end

  @doc false
  # What fetching reads.
  @spec fetch_faults(keyword()) :: [{[atom(), ...], term()}]
  def fetch_faults(env) do
    for(
      key <- [:ceiling, :now, :row_height, :timeout, :width],
      {:ok, value} <- [Keyword.fetch(env, key)],
      fault <- fault(key, value),
      do: fault
    ) ++ Macaw.Surface.Reader.faults(Keyword.fetch(env, :manager))
  end

  @doc false
  # What rendering reads beyond it, as a component's context would refuse it.
  @spec render_faults(keyword()) :: [{[atom(), ...], term()}]
  def render_faults(env) do
    given = Keyword.take(env, [:mode, :theme, :heading_level])
    filler = [mode: :socketless, instance: "env", size: {1, 1}, now: ~U[2000-01-01 00:00:00Z]]

    context =
      case Context.new(Keyword.merge(filler, given)) do
        {:ok, _context} -> []
        {:error, faults} -> faults
      end

    context ++ links_faults(Keyword.fetch(env, :links))
  end

  @doc false
  # The links a socketless render gives (spec/03 §3.3): `nil`, or a keyword list of the
  # params a visit arrived with (`%{}` unless given), `to`, the host's function from
  # params to an href, and `hidden`, the fields every POST form carries (a CSRF token,
  # spec/13 §3.5), names to text. Every fault at once, by key.
  @spec links_faults({:ok, term()} | :error) :: [{[atom(), ...], term()}]
  def links_faults(:error), do: []
  def links_faults({:ok, nil}), do: []

  def links_faults({:ok, links}) do
    if Keyword.keyword?(links) do
      unknown =
        for {key, _value} <- links,
            key not in [:params, :to, :hidden],
            do: {[:links, key], :unknown_key}

      hidden =
        case Keyword.fetch(links, :hidden) do
          {:ok, %{} = hidden} when not is_struct(hidden) ->
            for {name, text} <- hidden,
                not (is_binary(name) and is_binary(text)),
                do: {[:links, :hidden, name], {:type, :text}}

          {:ok, _other} ->
            [{[:links, :hidden], {:type, :map}}]

          :error ->
            []
        end

      params =
        case Keyword.fetch(links, :params) do
          {:ok, %{} = params} when not is_struct(params) -> []
          {:ok, _other} -> [{[:links, :params], {:type, :map}}]
          :error -> []
        end

      to =
        case Keyword.fetch(links, :to) do
          {:ok, to} when is_function(to, 1) -> []
          {:ok, _other} -> [{[:links, :to], :not_a_function}]
          :error -> [{[:links, :to], :required}]
        end

      unknown ++ params ++ to ++ hidden
    else
      [{[:links], {:type, :keyword}}]
    end
  end

  defp fault(:ceiling, n) when is_integer(n) and n > 0, do: []
  defp fault(:ceiling, _value), do: [{[:ceiling], {:type, :pos_integer}}]
  defp fault(:now, %DateTime{}), do: []
  defp fault(:now, _value), do: [{[:now], {:type, :time}}]
  defp fault(:timeout, n) when is_integer(n) and n >= 0, do: []
  defp fault(:timeout, _value), do: [{[:timeout], {:type, :non_neg_integer}}]
  defp fault(_size, n) when is_number(n) and n > 0, do: []
  defp fault(size, _value), do: [{[size], {:type, :pos_number}}]
end
