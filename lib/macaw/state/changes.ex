defmodule Macaw.State.Changes do
  @moduledoc false
  # A visitor's changes to a surface's sources (spec/13 §3, #453): each changed source's
  # overlay and the host's policy for it, held in the surface's state at `:session` scope
  # under `{:overlay, source}`, and the form feedback a refused row leaves for its cell.
  #
  # The overlays are built by `new/2` from the host's policies, applied by `apply/2`'s
  # `add`, `remove` and `reset: :all` actions, carried as text by a page's own forms and,
  # for an overlay `held: :session`, by session persistence, and read into every fetch of
  # the source (`Macaw.Surface.Fetch`).

  alias Macaw.Layers.Fault
  alias Macaw.Overlay
  alias Macaw.Overlay.Policy
  alias Macaw.State
  alias Macaw.Surface.Validated

  @doc false
  # The overlays and policies of a validated surface from the host's `overlays:`: `{:ok,
  # overlays, policies}`, an empty overlay for each changed source, or every fault by key at
  # `[:overlays | path]`: a changed source given no policy, `:required`; a policy for a
  # source no action changes, `{:unknown_source, name}`; a policy `Policy.new/1` refuses,
  # its faults; a declared param of the source `filters:` leaves out, `:required` at
  # `[:overlays, source, :filters, param]`, a filter of no param it declares
  # `{:unknown_param, param}` there, and one naming a field its schema lacks
  # `{:unknown_field, field}` there.
  @spec build(Validated.t(), term()) ::
          {:ok, %{String.t() => Overlay.t()}, %{String.t() => Policy.t()}}
          | {:error, [Fault.t(), ...]}
  def build(%Validated{changes: changes}, given) when is_map(given) and not is_struct(given) do
    unknown =
      for {name, _policy} <- given,
          not Map.has_key?(changes, name),
          do: {[:overlays, name], {:unknown_source, name}}

    {built, faults} =
      Enum.reduce(changes, {[], unknown}, fn {source, %{description: description}},
                                             {built, faults} ->
        at = [:overlays, source]

        case Map.fetch(given, source) do
          :error ->
            {built, [{at, :required} | faults]}

          {:ok, opts} ->
            case Policy.new(opts) do
              {:ok, policy} ->
                case filter_faults(policy, description, at) do
                  [] ->
                    {:ok, overlay} = Overlay.new(source, description.schema)
                    {[{source, overlay, policy} | built], faults}

                  more ->
                    {built, more ++ faults}
                end

              {:error, more} ->
                {built, for({path, reason} <- more, do: {at ++ path, reason}) ++ faults}
            end
        end
      end)

    case Fault.sort(faults) do
      [] ->
        {:ok, Map.new(built, fn {s, o, _p} -> {s, o} end),
         Map.new(built, fn {s, _o, p} -> {s, p} end)}

      all ->
        {:error, all}
    end
  end

  def build(%Validated{}, _other), do: {:error, [{[:overlays], {:type, :map}}]}

  # Every param the source declares is named by `filters:`, each by a field of its schema,
  # so the rows a visitor added answer a request as the source's own do.
  defp filter_faults(policy, description, at) do
    declared = Map.keys(description.params)

    missing =
      for param <- declared,
          not Map.has_key?(policy.filters, param),
          do: {at ++ [:filters, param], :required}

    named =
      for {param, field} <- policy.filters,
          reason = filter_fault(param, field, declared, description.schema),
          reason != nil,
          do: {at ++ [:filters, param], reason}

    missing ++ named
  end

  defp filter_fault(param, field, declared, schema) do
    cond do
      param not in declared -> {:unknown_param, param}
      field != nil and not Map.has_key?(schema.fields, field) -> {:unknown_field, field}
      true -> nil
    end
  end

  @doc false
  # The writes an `add`, a `remove` or a `reset: :all` action makes: `{effect,
  # {:overlay, source}, value}`.
  @spec writes(State.t(), map(), term()) :: [{atom(), {:overlay, String.t()}, term()}]
  def writes(_state, %{add: source}, value), do: [{:add, {:overlay, source}, value}]
  def writes(_state, %{remove: source}, value), do: [{:remove, {:overlay, source}, value}]

  def writes(%State{overlays: overlays}, %{reset: :all}, _value),
    do: for(source <- Enum.sort(Map.keys(overlays)), do: {:clear, {:overlay, source}, nil})

  def writes(_state, _action, _value), do: []

  @doc false
  # The overlay names an action changes, for `writes/2`: `{:overlay, source}` each.
  @spec names(State.t(), map()) :: [{:overlay, String.t()}]
  def names(state, action),
    do: for({_effect, name, _value} <- writes(state, action, nil), do: name)

  @doc false
  # The overlay writes applied in order, judged each by the source's schema, the host's row
  # rules and the policy's `write:` and `max:`: `{overlays, faults, changed}`, `changed`
  # the overlays a write moved. A write a viewer may not make is `:forbidden` at
  # `[:overlay, source]`; a row's faults are at `[:row | path]`, an identity's at
  # `[:identity | path]`.
  @spec apply(State.t(), [{atom(), {:overlay, String.t()}, term()}]) ::
          {%{String.t() => Overlay.t()}, [Fault.t()], [{:overlay, String.t()}]}
  def apply(%State{overlays: overlays, policies: policies}, writes) do
    {after_writes, faults} =
      Enum.reduce(writes, {overlays, []}, fn {effect, {:overlay, source}, value}, {acc, faults} ->
        overlay = Map.fetch!(acc, source)
        policy = Map.fetch!(policies, source)

        case changed(effect, overlay, value, policy) do
          {:ok, next} -> {Map.put(acc, source, next), faults}
          {:error, more} -> {acc, faults ++ more}
        end
      end)

    moved =
      for {source, overlay} <- after_writes,
          Map.fetch!(overlays, source) != overlay,
          do: {:overlay, source}

    {after_writes, faults, Enum.sort(moved)}
  end

  defp changed(:clear, overlay, _value, _policy), do: {:ok, Overlay.clear(overlay)}

  defp changed(_effect, overlay, _value, %Policy{write: false}),
    do: {:error, [{[:overlay, overlay.source], :forbidden}]}

  defp changed(:add, overlay, row, policy), do: Overlay.add(overlay, row, policy)
  defp changed(:remove, overlay, identity, policy), do: Overlay.remove(overlay, identity, policy)

  # -- carried as text ----------------------------------------------------------------

  @doc false
  # The overlays a carrier holds as text, JSON of each source's `Overlay.dump/1` by name:
  # those `held` names, `:visit` for a page's own forms, `:session` for session
  # persistence. `nil` when none of them holds a change, so a page that changed nothing
  # carries nothing.
  @spec dump(State.t(), [:visit | :session]) :: String.t() | nil
  def dump(%State{overlays: overlays, policies: policies}, held) do
    carried =
      for {source, overlay} <- overlays,
          Map.fetch!(policies, source).held in held,
          not Overlay.empty?(overlay),
          into: %{},
          do: {source, Overlay.dump(overlay)}

    if carried == %{}, do: nil, else: JSON.encode!(carried)
  end

  @doc false
  # The overlays read back from `dump/2`'s text: `{:ok, state, dropped}`. The text is
  # untrusted: over 64 KiB, not JSON or not an object, it is `{[:overlays], reason}` and
  # nothing is read; each overlay is read into an empty one by `Overlay.load/3`, every row
  # judged again, the rest dropped by path at `[:overlays, source | path]`; a source the
  # state holds no overlay of is `{:unknown_source, source}` there. Overlays of a `held`
  # the caller doesn't name are left as the state holds them.
  @spec load(State.t(), term(), [:visit | :session]) :: {:ok, State.t(), [Fault.t()]}
  def load(%State{} = state, text, _held) when is_binary(text) and byte_size(text) > 65_536,
    do: {:ok, state, [{[:overlays], {:limit, :bytes, 65_536, byte_size(text)}}]}

  def load(%State{} = state, text, held) when is_binary(text) do
    case JSON.decode(text) do
      {:ok, %{} = carried} -> loaded(state, carried, held)
      {:ok, _other} -> {:ok, state, [{[:overlays], {:type, :map}}]}
      {:error, _reason} -> {:ok, state, [{[:overlays], :json}]}
    end
  end

  def load(%State{} = state, nil, _held), do: {:ok, state, []}
  def load(%State{} = state, _other, _held), do: {:ok, state, [{[:overlays], {:type, :text}}]}

  defp loaded(state, carried, held) do
    {overlays, dropped} =
      carried
      |> Enum.sort()
      |> Enum.reduce({state.overlays, []}, fn {source, dump}, {acc, dropped} ->
        at = [:overlays, source]

        with {:ok, overlay} <- Map.fetch(acc, source),
             policy = Map.fetch!(state.policies, source),
             true <- policy.held in held do
          {:ok, read, faults} = Overlay.load(Overlay.clear(overlay), dump, policy)
          {Map.put(acc, source, read), dropped ++ for({p, r} <- faults, do: {at ++ p, r})}
        else
          _not_held -> {acc, dropped ++ [{at, {:unknown_source, source}}]}
        end
      end)

    {:ok, %{state | overlays: overlays}, dropped}
  end

  # -- a form sent ----------------------------------------------------------------------

  @doc false
  # `Macaw.State.submit/4`: a form a page sent, live or with no socket, read and applied.
  @spec submit(State.t(), Validated.t(), term(), term()) ::
          {:ok, State.t(), list()}
          | {:refused, State.t(), [Fault.t(), ...]}
          | {:error, [Fault.t(), ...]}
  def submit(%State{} = state, %Validated{} = validated, params, opts) do
    with {:ok, now, legal} <- submit_options(opts),
         {:ok, params} <- form_params(params) do
      {:ok, state, _dropped} = load(state, Map.get(params, "mw-changes"), [:visit])

      case Map.fetch(params, "mw-row") do
        {:ok, text} -> submit_row(state, validated, params, text, now, legal)
        :error -> submit_event(state, validated, params, now, legal)
      end
    end
  end

  defp submit_options(opts) do
    if is_list(opts) and Keyword.keyword?(opts) do
      unknown = for {key, _value} <- opts, key not in [:now, :legal], do: {[key], :unknown_key}

      now =
        case Keyword.fetch(opts, :now) do
          {:ok, %DateTime{}} -> []
          {:ok, _other} -> [{[:now], {:type, :time}}]
          :error -> [{[:now], :required}]
        end

      legal =
        case Macaw.State.Apply.options(Keyword.take(opts, [:legal])) do
          {:ok, _scopes, _legal} -> []
          {:error, faults} -> faults
        end

      case Fault.sort(unknown ++ now ++ legal) do
        [] -> {:ok, Keyword.fetch!(opts, :now), Keyword.get(opts, :legal, %{})}
        faults -> {:error, faults}
      end
    else
      {:error, [{[], {:type, :keyword}}]}
    end
  end

  defp form_params(%{"mw" => _payload} = params) when not is_struct(params), do: {:ok, params}
  defp form_params(_other), do: {:error, [{[], {:type, :event_params}}]}

  # A plain event a POST form sent, a remove control's or a reset's: read as the wire's,
  # and applied.
  defp submit_event(state, validated, params, now, legal) do
    with {:ok, event} <- Macaw.State.event(validated, Map.take(params, ["mw"]), now) do
      case Macaw.State.apply(state, event, legal: legal) do
        {:ok, state, changed} -> {:ok, state, changed}
        {:error, faults} -> {:refused, state, faults}
      end
    end
  end

  # An add form's row: the payload names the cell and its event, which must add to a
  # source; the row's text is read by the source's schema at this edge, then applied. A
  # refusal leaves the text entered and the faults with the cell.
  defp submit_row(state, validated, params, text, now, legal) do
    with {:ok, event} <- Macaw.State.event(validated, Map.take(params, ["mw"]), now),
         cell = Map.fetch!(validated.events, event.instance).cell,
         {:ok, source} <- adds(validated, cell, event.name) do
      entered = entered(text)

      with {:ok, row} <- Overlay.read_row(Map.fetch!(state.overlays, source), text),
           {:ok, applied, changed} <-
             Macaw.State.apply(state, %{event | value: row}, legal: legal) do
        {:ok, taken(applied, cell), changed}
      else
        {:error, faults} -> {:refused, refused(state, cell, entered, faults), faults}
      end
    end
  end

  defp adds(validated, cell, name) do
    case Enum.find_value(Map.fetch!(validated.cells, cell).actions, fn
           %{on: ^name, add: source} -> source
           _other -> nil
         end) do
      nil -> {:error, [{["mw-row"], {:no_add, name}}]}
      source -> {:ok, source}
    end
  end

  # The text a visitor entered, by field, kept to show again: text values only.
  defp entered(%{} = text) when not is_struct(text),
    do:
      for(
        {field, value} <- text,
        is_binary(field) and is_binary(value),
        into: %{},
        do: {field, value}
      )

  defp entered(_other), do: %{}

  # -- a form's feedback ----------------------------------------------------------------

  @doc false
  # The state holding a refused row's feedback for its cell: the text the visitor entered,
  # by field, and the faults by path, which the cell's next render shows at their fields.
  @spec refused(State.t(), String.t(), map(), [Fault.t()]) :: State.t()
  def refused(%State{feedback: feedback} = state, cell, entered, faults),
    do: %{state | feedback: Map.put(feedback, cell, %{entered: entered, faults: faults})}

  @doc false
  # The state with a cell's feedback cleared, after a row it sent is taken.
  @spec taken(State.t(), String.t()) :: State.t()
  def taken(%State{feedback: feedback} = state, cell),
    do: %{state | feedback: Map.delete(feedback, cell)}
end
