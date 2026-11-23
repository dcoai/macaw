defmodule Macaw.Surface.Cell do
  @moduledoc """
  A cell: one component placed in a surface (spec/06 §3.2).

    * `component`, the component's name as its package registers it, matched by spelling;
    * `kind`, the kind it renders as, or `nil`, the default, for the kind its placement
      gives it (spec/06 §2.6): `:navigation` in a navigation region, `:content` elsewhere;
    * `settings`, its settings by parameter name, inline, each the term it is, checked
      against the component's parameter types where the component is known (spec/06 §3.4);
    * `preset`, the name of a preset its settings stack over (spec/07 §1), or `nil`, the
      default, for settings carried inline: the component's defaults, then the preset,
      then `settings`, one fragment stack (`Macaw.Preset.stack/2`);
    * `slots`, each slot bound to a source: `%{source: name, fields: %{role => field},
      params: %{name => value}}`, a `many` role's fields a list, each param the term it is;
    * `place`, where it sits, as its surface's layout reads it: `%{x, y, w, h}` on the
      grid (spec/06 §3.3);
    * `actions`, what its component's events do: a list, each `%{on: event, set: state,
      value: {:event, path}}` (spec/03 §1.3), `%{on: event, reset: target}`, the states it
      takes back to where the page started, `:view`, `:page`, `:all` or a list of names
      (spec/03 §1.3), `%{on: event, add: source}` or `%{on: event, remove: source}`, a
      row added to or removed from the visitor's overlay of a source (spec/13 §3), or
      `%{on: event, navigate: page, params: %{name => value}}` (spec/06 §5);
      `nil`, the default, for its component's default actions, and `[]` for none;
    * `exports`, its own state it makes public (spec/03 §5.1): a map of an export's name
      to one of its parameters, whose per-cell state `<cell>.<param>` the surface exports
      under that name; `%{}` by default;
    * `panes`, a container's panes in order (spec/05 §5.1), each `%{name:, label:,
      surface:}`: the value of its `open` that shows it, the text naming it, and the
      surface it shows by name; `nil`, the default, for a cell that isn't a container.

  A setting, a request param or a slot's source may be `{:state, name}`, a binding to a
  state source (spec/03 §1.4), its name read as its spelling.

  Names are strings, normalized once here; an atom is read as its spelling, and no atom is
  made from one. A cell checks only its own shape: the types of its settings and params are
  its component's and its sources' (spec/06 §3.4).
  """

  alias Macaw.Layers.Names

  @enforce_keys [:component]
  defstruct component: nil,
            kind: nil,
            settings: %{},
            preset: nil,
            slots: %{},
            source: nil,
            place: nil,
            actions: nil,
            exports: %{},
            panes: nil

  @typedoc "Where a cell sits, as its layout reads it: `%{x, y, w, h}` on the grid."
  @type place :: term()
  @typedoc """
  An action: the event it runs on, and either the state it sets and from what (spec/03
  §1.3), the states it resets (spec/03 §1.3), the source whose overlay a row is added to
  or removed from (spec/13 §3), or the page it navigates to and its params, each an event
  path or a literal (spec/06 §5).
  """
  @type action ::
          %{on: String.t(), set: String.t(), value: {:event, atom() | list()}}
          | %{on: String.t(), reset: :view | :page | :all | [String.t(), ...]}
          | %{on: String.t(), add: String.t()}
          | %{on: String.t(), remove: String.t()}
          | %{on: String.t(), navigate: String.t(), params: %{String.t() => term()}}

  @type slot :: %{
          source: String.t() | {:state, String.t()},
          fields: %{String.t() => String.t() | [String.t()]},
          params: map()
        }

  @typedoc "A container's pane (spec/05 §5.1): its name, its label and its surface's name."
  @type pane :: %{name: String.t(), label: String.t(), surface: String.t()}

  @type t :: %__MODULE__{
          component: String.t(),
          kind: Macaw.Component.kind() | nil,
          settings: %{String.t() => term()},
          preset: String.t() | nil,
          slots: %{String.t() => slot()},
          source: slot() | nil,
          place: place() | nil,
          actions: [action()] | nil,
          exports: %{String.t() => String.t()},
          panes: [pane(), ...] | nil
        }

  @keys [
    :component,
    :kind,
    :settings,
    :preset,
    :slots,
    :source,
    :fields,
    :params,
    :place,
    :actions,
    :exports,
    :panes
  ]
  @pane_keys [:name, :label, :surface]
  @action_keys [:on, :set, :value]
  @navigate_keys [:navigate, :params]
  @reset_keys [:on, :reset]
  @change_keys [:add, :remove]
  @slot_keys [:source, :fields, :params]
  @doc "A cell's keys, in order."
  @spec keys() :: [atom(), ...]
  def keys, do: @keys

  @doc """
  A cell from a keyword list or a map with atom keys: `{:ok, cell}` or every fault at
  once, by path from the cell. `layout` is the layout that judges its place
  (`Macaw.Layout`), the grid by default; `nil` holds a place as given, for a layout only
  the host's registry knows, judged when the surface is validated. A cell with no place
  is a cell; whether its surface's layout needs one is the surface's question.
  """
  @spec new(keyword() | map(), module() | nil) ::
          {:ok, t()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def new(attrs, layout \\ Macaw.Layout.default())

  def new(attrs, layout) when is_list(attrs) do
    if Keyword.keyword?(attrs),
      do: new(Map.new(attrs), layout),
      else: {:error, [{[], {:type, :map}}]}
  end

  def new(%{} = attrs, layout) when not is_struct(attrs) do
    unknown = for key <- Map.keys(attrs), key not in @keys, do: {[key], :unknown_key}

    {component, c} = component(Map.get(attrs, :component))
    {kind, k} = kind(Map.get(attrs, :kind))
    {settings, s} = named(Map.get(attrs, :settings, %{}), [:settings])
    {preset, ps} = preset(Map.get(attrs, :preset))
    {slots, sl} = slots(Map.get(attrs, :slots, %{}))
    {source, so} = source(attrs, slots)
    {place, p} = place(Map.get(attrs, :place), layout)
    {actions, a} = actions(Map.get(attrs, :actions))
    {exports, e} = Macaw.Surface.Exports.new(Map.get(attrs, :exports, %{}), [:exports], false)
    {panes, pa} = panes(Map.get(attrs, :panes))

    cell = %__MODULE__{
      component: component,
      kind: kind,
      settings: settings,
      preset: preset,
      slots: slots,
      source: source,
      place: place,
      actions: actions,
      exports: exports,
      panes: panes
    }

    answer(unknown ++ c ++ k ++ s ++ ps ++ sl ++ so ++ p ++ a ++ e ++ pa, cell)
  end

  def new(_other, _layout), do: {:error, [{[], {:type, :map}}]}

  defp component(nil), do: {nil, [{[:component], :required}]}

  defp component(name) do
    case Names.name(name) do
      spelled when is_binary(spelled) and spelled != "" -> {spelled, []}
      _ -> {nil, [{[:component], {:type, :name}}]}
    end
  end

  # A preset's name (spec/07 §1), read as its spelling; which preset it is, and whether it
  # holds this cell's component's settings, is validation's.
  defp preset(nil), do: {nil, []}

  defp preset(name) do
    spelled = Names.name(name)

    if Macaw.Preset.name?(spelled),
      do: {spelled, []},
      else: {nil, [{[:preset], {:type, :name}}]}
  end

  defp kind(nil), do: {nil, []}

  defp kind(kind) do
    spelled = Names.name(kind)

    case Enum.find(Macaw.Component.kinds(), &(Atom.to_string(&1) == spelled)) do
      nil -> {nil, [{[:kind], {:unknown_kind, kind}}]}
      atom -> {atom, []}
    end
  end

  defp slots(%{} = slots) when not is_struct(slots) do
    Enum.reduce(slots, {%{}, []}, fn {name, binding}, {acc, faults} ->
      name = Names.name(name)

      if is_binary(name) and name != "" do
        {slot, more} = slot(binding, [:slots, name])
        {Map.put(acc, name, slot), faults ++ more}
      else
        {acc, faults ++ [{[:slots, name], {:type, :name}}]}
      end
    end)
  end

  defp slots(_other), do: {%{}, [{[:slots], {:type, :map}}]}

  # The shorthand for a component's one slot (spec/06 §3.2): `source`, with `fields` and
  # `params` beside it, a binding with no slot name, which validation gives its slot.
  defp source(attrs, slots) do
    case {Map.fetch(attrs, :source), Map.take(attrs, [:fields, :params])} do
      {:error, beside} when beside == %{} ->
        {nil, []}

      {:error, beside} ->
        {nil, for(key <- Enum.sort(Map.keys(beside)), do: {[key], {:requires, :source}})}

      {{:ok, _source}, _beside} when slots != %{} ->
        {nil, [{[:source], :source_and_slots}]}

      {{:ok, source}, beside} ->
        {binding, faults} = slot(Map.put(beside, :source, source), [])
        {binding, faults}
    end
  end

  defp slot(%{} = binding, path) when not is_struct(binding) do
    unknown =
      for key <- Map.keys(binding), key not in @slot_keys, do: {path ++ [key], :unknown_key}

    {source, s} =
      case Names.name(Map.get(binding, :source)) do
        nil -> {nil, [{path ++ [:source], :required}]}
        {:state, _name} = bound -> state_binding(bound, path ++ [:source])
        name when is_binary(name) and name != "" -> {name, []}
        _ -> {nil, [{path ++ [:source], {:type, :name}}]}
      end

    {fields, f} = fields(Map.get(binding, :fields, %{}), path ++ [:fields])
    {params, p} = named(Map.get(binding, :params, %{}), path ++ [:params])
    {%{source: source, fields: fields, params: params}, unknown ++ s ++ f ++ p}
  end

  defp slot(_other, path), do: {%{source: nil, fields: %{}, params: %{}}, [{path, {:type, :map}}]}

  defp fields(%{} = fields, path) when not is_struct(fields) do
    Enum.reduce(fields, {%{}, []}, fn {role, field}, {acc, faults} ->
      role = Names.name(role)

      case field_names(field) do
        {:ok, names} when is_binary(role) and role != "" -> {Map.put(acc, role, names), faults}
        _ -> {acc, faults ++ [{path ++ [role], {:type, :name}}]}
      end
    end)
  end

  defp fields(_other, path), do: {%{}, [{path, {:type, :map}}]}

  defp field_names(list) when is_list(list) do
    names = Enum.map(list, &Names.name/1)
    if Enum.all?(names, &(is_binary(&1) and &1 != "")), do: {:ok, names}, else: :error
  end

  defp field_names(field) do
    case Names.name(field) do
      name when is_binary(name) and name != "" -> {:ok, name}
      _ -> :error
    end
  end

  defp place(nil, _layout), do: {nil, []}
  defp place(given, nil), do: {given, []}

  defp place(given, layout) do
    case layout.place(given) do
      {:ok, place} -> {place, []}
      {:error, faults} -> {nil, for({path, reason} <- faults, do: {[:place | path], reason})}
    end
  end

  # Values by name: each key a name, read as its spelling, each value the term it is, a
  # binding to state with its name read as its spelling.
  defp named(%{} = map, path) when not is_struct(map) do
    Enum.reduce(map, {%{}, []}, fn {k, v}, {acc, faults} ->
      case Names.name(k) do
        key when is_binary(key) and key != "" ->
          case v do
            {:state, _name} ->
              {bound, more} = state_binding(v, path ++ [key])
              {Map.put(acc, key, bound), faults ++ more}

            _value ->
              {Map.put(acc, key, v), faults}
          end

        _ ->
          {acc, faults ++ [{path ++ [k], {:type, :name}}]}
      end
    end)
  end

  defp named(_other, path), do: {%{}, [{path, {:type, :map}}]}

  defp state_binding({:state, name}, path) do
    case Names.name(name) do
      spelled when is_binary(spelled) and spelled != "" -> {{:state, spelled}, []}
      _other -> {nil, [{path, {:type, :name}}]}
    end
  end

  # A cell's actions (spec/03 §1.3): their shape, here; whether the component declares the
  # event and the surface the state is validation's (spec/06 §3.4).
  defp actions(nil), do: {nil, []}

  defp actions(actions) when is_list(actions) do
    {built, faults} =
      actions
      |> Enum.with_index()
      |> Enum.map_reduce([], fn {action, i}, faults ->
        {built, more} = action(action, [:actions, i])
        {built, faults ++ more}
      end)

    {Enum.reject(built, &is_nil/1), faults}
  end

  defp actions(_other), do: {[], [{[:actions], {:type, :list}}]}

  # A `navigate` action (spec/06 §5): the page it goes to, and its params, each an event
  # path or a literal; whether the target declares them is the page's validation.
  defp action(%{navigate: _} = action, path)
       when not is_struct(action) and not is_map_key(action, :reset) do
    unknown =
      for key <- Map.keys(action),
          key not in @navigate_keys,
          key not in @action_keys,
          do: {path ++ [key], :unknown_key}

    both =
      if Map.has_key?(action, :set) or Map.has_key?(action, :value),
        do: [{path ++ [:navigate], :set_and_navigate}],
        else: []

    {on, o} = action_name(Map.fetch(action, :on), path ++ [:on])
    {to, t} = page_name(Map.fetch(action, :navigate), path ++ [:navigate])
    {params, p} = navigate_params(Map.get(action, :params, %{}), path ++ [:params])

    case unknown ++ both ++ o ++ t ++ p do
      [] -> {%{on: on, navigate: to, params: params}, []}
      faults -> {nil, faults}
    end
  end

  # A `reset` action (spec/03 §1.3): the states it takes back to their initial values,
  # `:view`, `:page` or a list of names; whether the names are the surface's states, and
  # of a scope a reset may take back, is validation's.
  defp action(%{reset: _} = action, path) when not is_struct(action) do
    unknown =
      for key <- Map.keys(action),
          key not in @reset_keys,
          key not in @action_keys,
          key not in @navigate_keys,
          key not in @change_keys,
          do: {path ++ [key], :unknown_key}

    other =
      if Enum.any?([:set, :value, :navigate, :params | @change_keys], &Map.has_key?(action, &1)),
        do: [{path ++ [:reset], :one_effect}],
        else: []

    {on, o} = action_name(Map.fetch(action, :on), path ++ [:on])
    {target, t} = reset_target(Map.fetch!(action, :reset), path ++ [:reset])

    case unknown ++ other ++ o ++ t do
      [] -> {%{on: on, reset: target}, []}
      faults -> {nil, faults}
    end
  end

  # An `add` or a `remove` action (spec/13 §3): the source whose overlay the event's row is
  # added to or removed from; whether the surface reads the source, and whether its
  # schema names a row, is validation's.
  defp action(%{} = action, path)
       when not is_struct(action) and (is_map_key(action, :add) or is_map_key(action, :remove)) do
    [effect | _] = for key <- @change_keys, Map.has_key?(action, key), do: key

    unknown =
      for key <- Map.keys(action),
          key not in [:on | @change_keys],
          key not in @action_keys,
          key not in @navigate_keys,
          do: {path ++ [key], :unknown_key}

    other =
      if Enum.any?([:set, :value, :navigate, :params, :reset], &Map.has_key?(action, &1)) or
           (Map.has_key?(action, :add) and Map.has_key?(action, :remove)),
         do: [{path ++ [effect], :one_effect}],
         else: []

    {on, o} = action_name(Map.fetch(action, :on), path ++ [:on])
    {source, s} = action_name(Map.fetch(action, effect), path ++ [effect])

    case unknown ++ other ++ o ++ s do
      [] -> {%{:on => on, effect => source}, []}
      faults -> {nil, faults}
    end
  end

  defp action(%{} = action, path) when not is_struct(action) do
    unknown =
      for key <- Map.keys(action), key not in @action_keys, do: {path ++ [key], :unknown_key}

    {on, o} = action_name(Map.fetch(action, :on), path ++ [:on])
    {set, s} = action_name(Map.fetch(action, :set), path ++ [:set])

    {value, v} =
      case Map.fetch(action, :value) do
        :error ->
          {nil, [{path ++ [:value], :required}]}

        {:ok, given} ->
          case Macaw.State.event_path(given) do
            {:ok, event_path} -> {event_path, []}
            :error -> {nil, [{path ++ [:value], {:type, :event_path}}]}
          end
      end

    case unknown ++ o ++ s ++ v do
      [] -> {%{on: on, set: set, value: value}, []}
      faults -> {nil, faults}
    end
  end

  defp action(_other, path), do: {nil, [{path, {:type, :action}}]}

  # A reset's target: the view, the page's view, or the named states, each a name read as
  # its spelling, at least one and each once.
  defp reset_target(word, _path) when word in [:view, "view"], do: {:view, []}
  defp reset_target(word, _path) when word in [:page, "page"], do: {:page, []}
  defp reset_target(word, _path) when word in [:all, "all"], do: {:all, []}

  defp reset_target([_ | _] = names, path) do
    {spelled, faults} =
      names
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn {given, i}, {spelled, faults} ->
        case Names.name(given) do
          name when is_binary(name) and name != "" ->
            if name in spelled,
              do: {spelled, faults ++ [{path ++ [i], {:duplicate, name}}]},
              else: {spelled ++ [name], faults}

          _other ->
            {spelled, faults ++ [{path ++ [i], {:type, :name}}]}
        end
      end)

    {spelled, faults}
  end

  defp reset_target(_other, path), do: {nil, [{path, {:type, :reset}}]}

  defp navigate_params(%{} = params, path) when not is_struct(params) do
    Enum.reduce(params, {%{}, []}, fn {given, value}, {acc, faults} ->
      name = Names.name(given)

      cond do
        not page_name?(name) ->
          {acc, faults ++ [{path ++ [given], {:type, :name}}]}

        match?({:event, _}, value) ->
          case Macaw.State.event_path(value) do
            {:ok, event_path} -> {Map.put(acc, name, event_path), faults}
            :error -> {acc, faults ++ [{path ++ [name], {:type, :event_path}}]}
          end

        true ->
          {Map.put(acc, name, value), faults}
      end
    end)
  end

  defp navigate_params(_other, path), do: {%{}, [{path, {:type, :map}}]}

  # A page's name, and its params', are lower-case words joined by `_` (spec/06 §1.1).
  defp page_name(:error, path), do: {nil, [{path, :required}]}

  defp page_name({:ok, name}, path) do
    spelled = Names.name(name)
    if page_name?(spelled), do: {spelled, []}, else: {nil, [{path, {:type, :name}}]}
  end

  defp page_name?(name), do: is_binary(name) and Regex.match?(~r/\A[a-z][a-z0-9_]*\z/, name)

  defp action_name(:error, path), do: {nil, [{path, :required}]}

  defp action_name({:ok, name}, path) do
    case Names.name(name) do
      spelled when is_binary(spelled) and spelled != "" -> {spelled, []}
      _other -> {nil, [{path, {:type, :name}}]}
    end
  end

  # A container's panes (spec/05 §5.1): their shape, here, every fault at once; whether
  # the cell is a container, and the surfaces they show, are validation's and the page's.
  defp panes(nil), do: {nil, []}

  defp panes([_ | _] = panes) do
    {built, faults, _names} =
      panes
      |> Enum.with_index()
      |> Enum.reduce({[], [], MapSet.new()}, fn {given, i}, {acc, faults, names} ->
        {pane, more} = pane(given, [:panes, i])

        cond do
          more != [] ->
            {acc, faults ++ more, names}

          MapSet.member?(names, pane.name) ->
            {acc, faults ++ [{[:panes, i, :name], {:duplicate, pane.name}}], names}

          true ->
            {acc ++ [pane], faults, MapSet.put(names, pane.name)}
        end
      end)

    {built, faults}
  end

  defp panes(_other), do: {nil, [{[:panes], {:type, {:list, :map}}}]}

  defp pane(given, path) when is_list(given) do
    if Keyword.keyword?(given) and given != [],
      do: pane(Map.new(given), path),
      else: {nil, [{path, {:type, :map}}]}
  end

  defp pane(%{} = given, path) when not is_struct(given) do
    unknown = for key <- Map.keys(given), key not in @pane_keys, do: {path ++ [key], :unknown_key}
    {name, n} = pane_name(Map.fetch(given, :name), path ++ [:name])
    {surface, s} = pane_name(Map.fetch(given, :surface), path ++ [:surface])

    {label, l} =
      case Map.fetch(given, :label) do
        :error -> {nil, [{path ++ [:label], :required}]}
        {:ok, label} when is_binary(label) and label != "" -> {label, []}
        {:ok, _other} -> {nil, [{path ++ [:label], {:type, :string}}]}
      end

    {%{name: name, label: label, surface: surface}, unknown ++ n ++ l ++ s}
  end

  defp pane(_other, path), do: {nil, [{path, {:type, :map}}]}

  # A pane's name and its surface's are names, as a cell's and a surface's are.
  defp pane_name(:error, path), do: {nil, [{path, :required}]}

  defp pane_name({:ok, given}, path) do
    spelled = Names.name(given)
    if page_name?(spelled), do: {spelled, []}, else: {nil, [{path, {:type, :name}}]}
  end

  defp answer([], value), do: {:ok, value}
  defp answer(faults, _value), do: {:error, Macaw.Layers.Fault.sort(faults)}
end
