defmodule Macaw.State.Reset do
  @moduledoc false
  # Taking states back to where the page started (spec/03 §1.3): the `reset` action's
  # effect, `Macaw.State.reset/3`, and `window`'s reset as its one-state case (§1.7.4).
  #
  # A reset writes each state's value in `state.initial`, the value `new/2` built: the
  # declaration resolved once, never a snapshot of anything a value resolves against, so a
  # relative window resets to a window relative to each fetch's now. Given the current
  # legal values of a `values_from` state, its initial is judged against them as a change
  # is (spec/07 §2.2): one no longer among them falls back to `nil`, always legal, and the
  # drop is reported by path. A state's declared default is its literal `initial`, the very
  # value judged, and a host's or a param's initial declares none, so `nil` is the only
  # legal default left. An illegal value is never written.
  #
  # It costs the states it resets: `index/1` lists, once, the names a view's and a page's
  # reset take back, and a named reset looks each name up, so no reset walks every state
  # the surface holds.

  alias Macaw.Layers.Fault
  alias Macaw.State
  alias Macaw.State.{Apply, Source}

  @refused [:session, :shared]

  @doc false
  # The names a view's reset and a page's reset take back, each in name order, built once
  # by `new/2`: a view's every `:surface` state, the standard and per-cell ones among
  # them, and a page's those and every `:page` state. A mirror is the export's, put by the
  # page, and is never reset; a preference is the viewer's, reset only when named.
  @spec index(%{String.t() => Source.t()}, [String.t()]) :: %{
          view: [String.t()],
          page: [String.t()]
        }
  def index(declared, standard) do
    held =
      for {name, %Source{scope: scope, from: nil}} <- declared,
          scope in [:surface, :page],
          do: {name, scope}

    view = Enum.sort(standard ++ for({name, :surface} <- held, do: name))
    page = Enum.sort(view ++ for({name, :page} <- held, do: name))
    %{view: view, page: page}
  end

  @doc false
  # The names a target takes back: `{:ok, names}` in name order, or its faults at
  # `[:reset | path]`. A name must be a held state of the surface, of a scope a reset may
  # take back, and not a mirror.
  @spec names(State.t(), term()) :: {:ok, [String.t()]} | {:error, [Fault.t(), ...]}
  def names(%State{resets: resets}, target) when target in [:view, :page],
    do: {:ok, Map.fetch!(resets, target)}

  # The view and the visitor's changes to the sources (spec/13 §3.6): the view's names,
  # and every overlay, which `reset/3` clears.
  def names(%State{resets: resets}, :all), do: {:ok, Map.fetch!(resets, :view)}

  def names(%State{} = state, [_ | _] = names) do
    faults =
      for {name, i} <- Enum.with_index(names),
          fault = fault(state, name),
          fault != nil,
          do: {[:reset, i], fault}

    duplicates =
      for {name, i} <- Enum.with_index(names),
          name in Enum.take(names, i),
          do: {[:reset, i], {:duplicate, name}}

    case Fault.sort(faults ++ duplicates) do
      [] -> {:ok, names |> Enum.uniq() |> Enum.sort()}
      all -> {:error, all}
    end
  end

  def names(%State{}, _other), do: {:error, [{[:reset], {:type, :reset}}]}

  defp fault(state, name) do
    cond do
      Apply.local?(state, name) -> {:local_state, name}
      not (is_binary(name) and Map.has_key?(state.values, name)) -> {:unknown_state, name}
      true -> declared_fault(Map.get(state.declared, name), name)
    end
  end

  defp declared_fault(%Source{from: {:export, _, _}}, name), do: {:mirrored, name}

  defp declared_fault(%Source{scope: scope}, _name) when scope in @refused,
    do: {:reset_scope, scope}

  defp declared_fault(_source_or_standard, _name), do: nil

  @doc false
  # The names an action resets, as `writes/2` lists them, without judging them: a target
  # validation accepted.
  @spec targets(State.t(), :view | :page | [String.t(), ...]) :: [String.t()]
  def targets(%State{resets: resets}, target) when target in [:view, :page],
    do: Map.fetch!(resets, target)

  def targets(%State{resets: resets}, :all), do: Map.fetch!(resets, :view)

  def targets(%State{}, names) when is_list(names), do: names

  @doc false
  # Each name's reset value, `{name, value}` in the names' order, and the drops: an
  # initial no longer among the legal values given for it is `{:not_allowed, value}` at
  # `[:state, name]`, and falls back.
  @spec values(State.t(), [String.t()], map()) :: {[{String.t(), term()}], [Fault.t()]}
  def values(%State{} = state, names, legal) do
    {writes, dropped} =
      Enum.reduce(names, {[], []}, fn name, {writes, dropped} ->
        case value(state, name, legal) do
          {:ok, value} -> {[{name, value} | writes], dropped}
          {:fallback, value, fault} -> {[{name, value} | writes], [fault | dropped]}
        end
      end)

    {Enum.reverse(writes), Enum.reverse(dropped)}
  end

  @doc false
  # One state's reset value: its initial, judged against its current legal values when
  # the host gives them for it.
  @spec value(State.t(), String.t(), map()) ::
          {:ok, term()} | {:fallback, term(), Fault.t()}
  def value(%State{} = state, name, legal) do
    initial = Map.fetch!(state.initial, name)

    case {Map.get(state.declared, name), Map.fetch(legal, name)} do
      {%Source{values_from: from}, {:ok, allowed}} when from != nil ->
        if legal?(initial, allowed) do
          {:ok, initial}
        else
          {:fallback, nil, {[:state, name], {:not_allowed, initial}}}
        end

      _unchecked ->
        {:ok, initial}
    end
  end

  defp legal?(nil, _allowed), do: true

  defp legal?(value, allowed),
    do: Enum.all?(List.wrap(value), &MapSet.member?(allowed, Macaw.Surface.Legal.spelled(&1)))

  @doc false
  # `Macaw.State.reset/3`'s opts: `{:ok, legal}`, the legal values by name as `apply/3`
  # reads them, or the opts' faults.
  @spec options(term()) :: {:ok, map()} | {:error, [Fault.t(), ...]}
  def options(opts) do
    if is_list(opts) and Keyword.keyword?(opts) do
      unknown = for {key, _value} <- opts, key != :legal, do: {[key], :unknown_key}

      case {unknown, Apply.options(Keyword.take(opts, [:legal]))} do
        {[], {:ok, _scopes, legal}} -> {:ok, legal}
        {unknown, {:ok, _scopes, _legal}} -> {:error, Fault.sort(unknown)}
        {unknown, {:error, faults}} -> {:error, Fault.sort(unknown ++ faults)}
      end
    else
      {:error, [{[], {:type, :keyword}}]}
    end
  end

  @doc false
  # Takes the target's states back (`Macaw.State.reset/3`).
  @spec reset(State.t(), term(), term()) ::
          {:ok, State.t(), [String.t()], [Fault.t()]} | {:error, [Fault.t(), ...]}
  def reset(%State{} = state, target, opts) do
    with {:ok, legal} <- options(opts),
         {:ok, names} <- names(state, target) do
      {writes, dropped} = values(state, names, legal)
      values = Enum.reduce(writes, state.values, fn {name, v}, acc -> Map.put(acc, name, v) end)
      changed = for {name, v} <- writes, Map.fetch!(state.values, name) != v, do: name

      # `:all` also takes back the visitor's changes to the sources (spec/13 §3.6).
      {overlays, [], moved} =
        Macaw.State.Changes.apply(state, Macaw.State.Changes.writes(state, %{reset: target}, nil))

      {:ok, %{state | values: values, overlays: overlays}, moved ++ changed, dropped}
    end
  end
end
