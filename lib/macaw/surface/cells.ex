defmodule Macaw.Surface.Cells do
  @moduledoc false
  # A validated surface's cells and its chrome (spec/06 §3.6): what `render/3` renders,
  # split so a runtime renders each cell on its own and the whole still equals `render/3`.
  #
  # Each cell renders with its context, its drawn state, and its deliveries or its value.
  # Each setting bound to a state renders at the state's value (spec/03 §1.4): a pure
  # component renders with it, and a contained one receives it through its `bound/3`. Given
  # `links:` and rendering `:socketless`, each cell's context carries a link builder: the
  # href of the state an event would give, written into the URL (spec/03 §3.3). The chrome
  # is the surface's `div`, its title at its level and its layout's container.
  #
  # A container cell's settings hold `"panes"`, its panes in order with the markup of the
  # shown ones the host hands in `panes:` (spec/05 §5.2); a pane not shown is `nil`, so it
  # is never rendered.
  #
  # `cells/4` builds the named cells, what every cell is built from judged once for all of
  # them; `cells/3` is it over the reading order and `cell/4` over one name, so each cell is
  # the one `cell/4` builds. What a cell's render reads that no env changes, its instance,
  # classes, bindings and schemas, validation built once (`Validated`'s `rendering`).

  alias Macaw.Component
  alias Macaw.Component.{Assigns, Context, Drawn}
  alias Macaw.Data.Event
  alias Macaw.State
  alias Macaw.State.Bound
  alias Macaw.State.Persistence.Url
  alias Macaw.Surface.{Judged, Prepared, Validated}

  @doc false
  @spec cells(Validated.t(), map(), keyword()) ::
          {:ok, [Macaw.Surface.cell_spec()]} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def cells(validated, fetched, env) do
    with {:ok, given} <- given(validated, fetched, env), do: some(given, validated.order)
  end

  @doc false
  @spec cells(Validated.t(), [String.t()], map(), keyword()) ::
          {:ok, [Macaw.Surface.cell_spec()]} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def cells(validated, names, fetched, env) when is_list(names) do
    with {:ok, given} <- given(validated, fetched, env),
         :ok <- known_all(validated, names) do
      some(given, names)
    end
  end

  def cells(_validated, _names, _fetched, _env), do: {:error, [{[:names], {:type, :list}}]}

  @doc false
  @spec values(Validated.t(), map(), keyword()) ::
          {:ok, %{String.t() => term()}} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def values(validated, fetched, env) do
    with {:ok, cells} <- cells(validated, fetched, env) do
      {:ok,
       for(
         %{name: name, assigns: assigns} <- cells,
         Map.fetch!(validated.cells, name).declarations.isolation == :contained,
         into: %{},
         do: {name, assigns.value}
       )}
    end
  end

  # Each named cell built from one judgment, every cell's faults at once.
  defp some(given, names) do
    built = Enum.map(names, &one(given, &1))

    case for({:error, faults} <- built, fault <- faults, do: fault) do
      [] -> {:ok, for({:ok, cell} <- built, do: cell)}
      faults -> {:error, faults}
    end
  end

  defp known_all(validated, names) do
    case for(name <- names, not is_map_key(validated.cells, name), do: name) do
      [] -> :ok
      unknown -> {:error, for(name <- unknown, do: {[:names], {:unknown_cell, name}})}
    end
  end

  @doc false
  @spec cell(Validated.t(), String.t(), map(), keyword()) ::
          {:ok, Macaw.Surface.cell_spec()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def cell(validated, name, fetched, env) do
    with {:ok, given} <- given(validated, fetched, env),
         :ok <- known(validated, name),
         {:ok, [cell]} <- some(given, [name]) do
      {:ok, cell}
    end
  end

  defp known(validated, name) do
    if is_map_key(validated.cells, name),
      do: :ok,
      else: {:error, [{[:name], {:unknown_cell, name}}]}
  end

  # What every cell is built from, judged once (`Macaw.Surface.Judged`), at a cost
  # independent of the surface's cells: the arguments' types, the env's values as a cell's
  # context would refuse them, every fault at once, then the state resolved, the link
  # builder and the cells' level.
  defp given(%Validated{} = validated, fetched, env) when is_map(fetched) and is_list(env) do
    if Keyword.keyword?(env),
      do: judged(validated, fetched, Judged.judge(validated, env, [:cells])),
      else: {:error, [{[], {:type, :keyword}}]}
  end

  defp given(%Validated{}, fetched, _env) when is_map(fetched),
    do: {:error, [{[], {:type, :keyword}}]}

  defp given(%Validated{}, _fetched, _env), do: {:error, [{[:fetched], {:type, :map}}]}
  defp given(_validated, _fetched, _env), do: {:error, [{[:validated], {:type, :validated}}]}

  @doc false
  # The cells of `names` built from an env judged already (`render/2`'s, #412): `{:ok,
  # cells}`, or the cells' judgment's faults.
  @spec judged_cells(Validated.t(), [String.t()], map(), Judged.t()) ::
          {:ok, [Macaw.Surface.cell_spec()]} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def judged_cells(validated, names, fetched, judged) do
    with {:ok, given} <- judged(validated, fetched, judged), do: some(given, names)
  end

  defp judged(validated, fetched, %Judged{cells: :ok} = judged) do
    {:ok,
     %{
       validated: validated,
       fetched: fetched,
       level: judged.level,
       env: judged.env,
       state: judged.state,
       values: judged.state.values
     }}
  end

  defp judged(_validated, _fetched, %Judged{cells: {:error, faults}}), do: {:error, faults}

  # One cell of a known name, built from what was judged: its cost is its own.
  defp one(%{validated: validated, fetched: fetched} = given, name),
    do: entry(validated, name, fetched, given.level, given.env, given.state)

  # The cells' link builder (spec/03 §3.3): with `links:` and in `:socketless`, an event's
  # href is the host's `to` of the params a visit arrived with, the state the event would
  # give written into them, as a click would apply it. An event the state refuses has no
  # link, as its click would change nothing, and neither has one that changes a visitor's
  # overlay (spec/13 §3.5): a change held on the server is a write, sent as a POST, never
  # a GET anyone could follow.
  defp link(state, env) do
    case Keyword.get(env, :links) do
      nil ->
        nil

      links ->
        if env[:mode] == :socketless do
          params = Keyword.get(links, :params, %{})
          to = Keyword.fetch!(links, :to)
          now = Keyword.fetch!(env, :now)
          &href(state, &1, params, to, now)
        end
    end
  end

  defp href(state, event, params, to, now) do
    attrs = [
      name: event.name,
      instance: event.instance,
      value: event.value,
      identity: event.identity,
      initiator: :visitor,
      time: now
    ]

    with {:ok, event} <- Event.new(attrs),
         {:ok, next, changed} <- State.apply(state, event),
         false <- Enum.any?(changed, &match?({:overlay, _source}, &1)) do
      to.(State.persist(next, Url, params))
    else
      {:error, _faults} -> nil
      true -> nil
    end
  end

  defp entry(validated, name, fetched, level, env, state) do
    case Map.fetch(fetched, name) do
      {:ok, %{deliveries: %{} = deliveries, drawn: drawn}} when not is_struct(deliveries) ->
        if drawn in Drawn.all(),
          do: built(validated, name, deliveries, drawn, level, env, state),
          else: {:error, [{[:fetched, name, :drawn], {:type, :drawn}}]}

      {:ok, _other} ->
        {:error, [{[:fetched, name], {:type, :fetched}}]}

      :error ->
        {:error, [{[:fetched, name], :required}]}
    end
  end

  @doc false
  # The context a cell renders in (spec/06 §3.6), the one its budget is asked in too
  # (§3.5): its mode, instance, declared size, the cells' heading level, the theme, now,
  # its bindings and schemas, and the link builder. `env` holds the defaults filled in and
  # `:link`, as `context_env/2` gives them.
  #
  # A `:pure` cell handed a selection carries it too (spec/03 §1.7.7), given as `selection`;
  # every other context is built without the field, so it is the value it was. A budget is
  # asked with none: a selection is drawn, never fetched (§1.5).
  #
  # Every part is judged already (#409), so the context is built with
  # `Context.validated/1`, judging none of them again: the instance, bindings and schemas
  # by validation (`Validated`'s `rendering`), the size by the layout's `size/4` of the
  # judged width and row height, the mode, theme, heading level and now by the cells'
  # judgment of the env (`Macaw.Surface.Judged`), the preferences from the resolved state,
  # whose writes are judged, the link builder built here, and the selection from the
  # state's judged value (`Macaw.State.Selection.handed/2`). It is the context
  # `Context.new/1` judges from the same parts; `Macaw.Surface.Env` judges an unvalidated
  # env with `new/1`.
  @spec context(Validated.t(), String.t(), keyword(), pos_integer(), [
          {:selection, Context.selection()}
        ]) :: Context.t()
  def context(validated, name, env, level, selection \\ []) do
    rendering = Map.fetch!(validated.rendering, name)
    {layout, options} = validated.layout
    place = Map.fetch!(validated.surface.cells, name).place

    Context.validated(
      [
        mode: env[:mode],
        instance: rendering.instance,
        size: layout.size(place, options, env[:width], env[:row_height]),
        heading_level: level,
        theme: Keyword.get_lazy(env, :theme, &Macaw.Layers.Theme.default/0),
        preferences:
          Keyword.get_lazy(env, :preferences, fn -> Macaw.State.Preferences.context(%{}) end),
        now: Keyword.fetch!(env, :now),
        bindings: rendering.bindings,
        schemas: rendering.schemas,
        link: env[:link],
        # The design's colors for a field's values, judged with the surface (#482).
        colors: validated.surface.colors
      ] ++ selection
    )
  end

  # The selection a cell's context carries: a pure cell's when one is handed, else none.
  defp selection(%{declarations: %{isolation: :pure}}, handed) when handed != nil,
    do: [selection: handed]

  defp selection(_cell, _handed), do: []

  @doc false
  # The env every cell's context is built from, the link builder of the resolved state put
  # in, and the cells' heading level: one below the surface's title when it has one. `env`
  # holds its defaults filled in already (`Macaw.Surface.Judged`), which calls this once.
  # The viewer's theme (`Macaw.Surface.Theme.chosen/2`), when one is chosen, is the theme
  # every cell renders in, whatever `theme:` the env gave; with none, the env's stands.
  @spec context_env(Validated.t(), keyword(), State.t()) :: {keyword(), pos_integer()}
  def context_env(validated, env, state) do
    {chosen, _faults} = Macaw.Surface.Theme.chosen(validated, state.values)
    env = Keyword.put(env, :link, link(state, env))
    # The viewer's preferences reach every cell's context (spec/03 §1.7.3).
    env = Keyword.put(env, :preferences, Macaw.State.Preferences.context(state.values))
    env = if chosen, do: Keyword.put(env, :theme, chosen), else: env

    {env, level(validated, env[:heading_level])}
  end

  @doc false
  # The cells' heading level from the env's: one below the surface's title when it has one.
  @spec level(Validated.t(), pos_integer()) :: pos_integer()
  def level(validated, heading_level),
    do: if(validated.surface.title, do: min(heading_level + 1, 6), else: heading_level)

  @doc false
  # The settings a cell renders with (spec/06 §3.6): each bound parameter at its state's
  # value in `values`, and a container's panes from `env`.
  @spec settings(Validated.t(), String.t(), keyword(), map()) :: map()
  def settings(validated, name, env, values) do
    cell = Map.fetch!(validated.cells, name)
    cell |> Bound.settings(values) |> panes(cell, name, env)
  end

  defp built(validated, name, deliveries, drawn, level, env, state) do
    values = state.values
    cell = Map.fetch!(validated.cells, name)
    rendering = Map.fetch!(validated.rendering, name)
    settings = settings(validated, name, env, values)
    {settings, drawn} = choices(validated, cell, settings, env, state, drawn)
    settings = Macaw.Surface.Changes.settings(validated, name, settings, env, state)

    handed = handed(validated, name, values)
    context = context(validated, name, env, level, selection(cell, handed))
    {deliveries, value} = delivered(cell, name, context, deliveries, settings, handed, env)

    with {:ok, prepared} <- Prepared.fetch(rendering.prepared, cell.module, settings, context),
         {:ok, assigns} <-
           Assigns.new(
             context: context,
             settings: settings,
             declarations: cell.declarations,
             drawn: drawn,
             deliveries: deliveries,
             value: value,
             prepared: prepared
           ) do
      {:ok,
       %{
         name: name,
         module: cell.module,
         kind: cell.kind,
         classes: rendering.classes,
         instance: rendering.instance,
         assigns: assigns
       }}
    else
      {:error, faults} ->
        {:error, for({path, reason} <- faults, do: {[:cells, name | path], reason})}
    end
  end

  # A container cell's panes in its settings (spec/05 §5.2): each its name, its label,
  # whether it shows and the markup the host handed for it, empty when none was, `nil` for
  # a pane not shown. Any other cell's settings are as they are.
  defp panes(settings, %{kind: :container, panes: [_ | _] = panes} = cell, name, env) do
    handed = env |> Keyword.get(:panes, %{}) |> Map.get(name, %{})
    names = Enum.map(panes, & &1.name)
    shown = Macaw.Container.shown_names(cell, settings, names, env[:mode])

    Map.put(
      settings,
      "panes",
      for pane <- panes do
        open = pane.name in shown

        %{
          "name" => pane.name,
          "label" => pane.label,
          "open" => open,
          "html" => if(open, do: Map.get(handed, pane.name, {:safe, ""}))
        }
      end
    )
  end

  defp panes(settings, _cell, _name, _env), do: settings

  # A control cell's choices and form in its settings (spec/05 §6.7), and the drawn state
  # it renders in; any other cell's are as they are.
  defp choices(validated, %{choices: [_ | _]} = cell, settings, env, state, drawn),
    do: Macaw.Surface.Choices.settings(validated, cell, settings, env, state, drawn)

  defp choices(_validated, _cell, settings, _env, _state, drawn), do: {settings, drawn}

  # The selection a cell is handed in its own fields (spec/03 §1.7), `nil` for a cell it
  # isn't handed to or when nothing is selected.
  defp handed(validated, name, values) do
    case Map.fetch(validated.identities, name) do
      {:ok, fields} -> Macaw.State.Selection.handed(fields, Map.get(values, "selection"))
      :error -> nil
    end
  end

  # A pure cell's deliveries; a contained cell's value, the one `values:` gives for it, or
  # built from its transitions.
  defp delivered(cell, name, context, deliveries, settings, handed, env) do
    case {cell.declarations.isolation, Map.fetch(Keyword.get(env, :values, %{}), name)} do
      {:pure, _given} -> {deliveries, nil}
      {:contained, {:ok, value}} -> {%{}, value}
      {:contained, :error} -> {%{}, value(cell, context, deliveries, settings, handed)}
    end
  end

  # A contained component's value: init at its settings with each bound parameter at its
  # default, each delivered slot in name order, each bound setting through `bound/3` in
  # name order, the selection it is handed through `bound/3` when one is, then its size.
  # With nothing selected no transition runs, so a cell is built as it always was.
  defp value(cell, context, deliveries, settings, handed) do
    value = Component.init(cell.module, cell.settings, context)

    value =
      deliveries
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.reduce(value, fn {slot, delivery}, v ->
        Component.delivery(cell.module, v, slot, delivery)
      end)

    value =
      cell.bound
      |> Enum.sort()
      |> Enum.reduce(value, fn {param, _state}, v ->
        Component.bound(cell.module, v, param, Map.fetch!(settings, param))
      end)

    value =
      if handed == nil,
        do: value,
        else: Component.bound(cell.module, value, "selection", handed)

    Component.size(cell.module, value, context.size)
  end

  @doc false
  @spec chrome(Validated.t(), keyword()) ::
          {:ok, Macaw.Surface.chrome()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def chrome(%Validated{} = validated, env) when is_list(env) do
    if Keyword.keyword?(env),
      do: judged_chrome(validated, Judged.judge(validated, env, [:chrome])),
      else: {:error, [{[], {:type, :keyword}}]}
  end

  def chrome(%Validated{}, _env), do: {:error, [{[], {:type, :keyword}}]}
  def chrome(_validated, _env), do: {:error, [{[:validated], {:type, :validated}}]}

  @doc false
  # The chrome from an env judged already (`render/2`'s, #412).
  @spec judged_chrome(Validated.t(), Judged.t()) ::
          {:ok, Macaw.Surface.chrome()} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def judged_chrome(validated, %Judged{chrome: :ok, env: env} = judged) do
    surface = validated.surface
    {layout, options} = validated.layout
    level = env[:heading_level]
    title = if surface.title, do: title(surface.title, level), else: []

    {:ok,
     %{
       open:
         {:safe,
          [
            ~s(<div class="#{surface_class(judged.theme)}" id="#{surface.name}">),
            title,
            ~s(<div class="#{layout.container(options)}">)
          ]},
       close: {:safe, "</div></div>"}
     }}
  end

  def judged_chrome(_validated, %Judged{chrome: {:error, faults}}), do: {:error, faults}

  # The surface's classes: the viewer's theme's class beside `mw-surface` when one is
  # chosen (spec/11 §1), so its custom properties scope every cell; none chosen, as always.
  defp surface_class(nil), do: "mw-surface"
  defp surface_class(theme), do: "mw-surface " <> Macaw.Surface.Theme.class(theme)

  defp title(text, level),
    do: [~s(<h#{level} class="mw-surface-title">), escape(text), "</h#{level}>"]

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
