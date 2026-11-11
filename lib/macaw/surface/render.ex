defmodule Macaw.Surface.Render do
  @moduledoc false
  # Rendering a validated surface (spec/06 §3.6): its title at its level, then one `div`
  # per cell in reading order, with the grid's classes and the instance's id, each cell
  # rendered with its context, its drawn state, and its deliveries or its value. Each
  # setting bound to a state renders at the state's value (spec/03 §1.4): a pure component
  # renders with it, and a contained one receives it through its `bound/3`. Given `links:`
  # and rendering `:socketless`, each cell's context carries a link builder: the href of
  # the state an event would give, written into the URL (spec/03 §3.3).

  alias Macaw.Component
  alias Macaw.Component.{Assigns, Context}
  alias Macaw.Data.Event
  alias Macaw.State
  alias Macaw.State.Bound
  alias Macaw.State.Persistence.Url
  alias Macaw.Surface.{Env, Validated}

  @defaults [mode: :socketless, heading_level: 2, width: 1200, row_height: 64]

  @doc false
  @spec render(Validated.t(), map(), keyword()) :: Phoenix.HTML.safe()
  def render(%Validated{} = validated, fetched, env) when is_map(fetched) and is_list(env) do
    env = Keyword.merge(@defaults, env)
    surface = validated.surface
    level = env[:heading_level]
    title = if surface.title, do: title(surface.title, level), else: []
    cell_level = if surface.title, do: min(level + 1, 6), else: level

    {layout, options} = validated.layout
    state = state(validated, Keyword.get(env, :state))
    env = Keyword.put(env, :link, link(state, env))

    cells =
      for name <- validated.order do
        cell(validated, name, Map.fetch!(fetched, name), cell_level, env, state.values)
      end

    {:safe,
     [
       ~s(<div class="mw-surface" id="#{surface.name}">),
       title,
       ~s(<div class="#{layout.container(options)}">),
       cells,
       "</div></div>"
     ]}
  end

  defp title(text, level),
    do: [~s(<h#{level} class="mw-surface-title">), escape(text), "</h#{level}>"]

  # The state rendered at: the state given, or the initial values. Rendering has no fault
  # to answer, so a state it can't render at is a wrong call (spec/00 §4.3), refused by the
  # match as a context it can't build is.
  defp state(validated, state) do
    {:ok, state} = State.resolve(validated, state)
    state
  end

  # The cells' link builder (spec/03 §3.3): with `links:` and in `:socketless`, an event's
  # href is the host's `to` of the params a visit arrived with, the state the event would
  # give written into them, as a click would apply it. An event the state refuses has no
  # link, as its click would change nothing. Links that can't be used are a wrong call, as
  # `show/2` answers their faults.
  defp link(state, env) do
    case Keyword.get(env, :links) do
      nil ->
        nil

      links ->
        [] = Env.links_faults({:ok, links})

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
         {:ok, next, _changed} <- State.apply(state, event) do
      to.(State.persist(next, Url, params))
    else
      {:error, _faults} -> nil
    end
  end

  defp cell(validated, name, %{deliveries: deliveries, drawn: drawn}, level, env, values) do
    cell = Map.fetch!(validated.cells, name)
    settings = Bound.settings(cell, values)
    {layout, options} = validated.layout
    place = Map.fetch!(validated.surface.cells, name).place
    kind = Map.fetch!(validated.surface.cells, name).kind
    instance = "#{validated.surface.name}-#{name}"

    {:ok, context} =
      Context.new(
        mode: env[:mode],
        instance: instance,
        size: layout.size(place, options, env[:width], env[:row_height]),
        heading_level: level,
        theme: Keyword.get_lazy(env, :theme, &Macaw.Layers.Theme.default/0),
        now: Keyword.fetch!(env, :now),
        bindings: Map.new(cell.slots, fn {slot, %{fields: fields}} -> {slot, fields} end),
        schemas: Map.new(cell.slots, fn {slot, %{description: d}} -> {slot, d.schema} end),
        link: env[:link]
      )

    {deliveries, value} =
      case cell.declarations.isolation do
        :pure -> {deliveries, nil}
        :contained -> {%{}, value(cell, context, deliveries, settings)}
      end

    {:ok, assigns} =
      Assigns.new(
        context: context,
        settings: settings,
        declarations: cell.declarations,
        drawn: drawn,
        deliveries: deliveries,
        value: value
      )

    [
      ~s(<div class="#{layout.classes(place, options)}" id="#{instance}">),
      cell.module.render(kind, assigns) |> Phoenix.HTML.Safe.to_iodata(),
      "</div>"
    ]
  end

  # A contained component's value: init at its settings with each bound parameter at its
  # default, each delivered slot in name order, each bound setting through `bound/3` in
  # name order, then its size.
  defp value(cell, context, deliveries, settings) do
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

    Component.size(cell.module, value, context.size)
  end

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
