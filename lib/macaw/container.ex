defmodule Macaw.Container do
  @moduledoc """
  The core's side of a container (spec/05 §5): a component of kind `:container` whose
  content is surfaces, its panes.

  `macaw_component` owns the kind, its patterns and rendering the panes a container is
  handed in `@settings["panes"]`; the core owns the rest (spec/05 §7):

    * **panes are surfaces** a container cell lists under `panes` (`Macaw.Surface.Cell`),
      each with its own state, resolved by `Macaw.Page.validate/3` and held once on the
      page (`Macaw.Page.surfaces/1`);
    * **they render lazily and compute eagerly:** every pane is a surface of the page,
      shown or not, and `shown/3` says which ones render now; `render/3` renders a page
      surface with its shown panes, and no other;
    * **opening one is a view change,** the container's `open` event setting its per-cell
      state `<cell>.open` (spec/03 §1.3), never a navigation;
    * **nesting is only through containers,** to a depth of `max_depth/0`.

  It is also a behavior the built-in containers implement beside `Macaw.Component`, with
  two optional callbacks a third-party container may give too: `panes/0`, the count of
  panes it takes, one or more without it; and `shown/2`, the panes it shows for its
  settings, without it the pane its `open` setting names, else the first.
  """

  alias Macaw.Component.Mode
  alias Macaw.Layers.Fault
  alias Macaw.{Page, State, Surface}
  alias Macaw.State.Bound
  alias Macaw.Surface.{Cells, Fetch, Judged}

  @doc "The panes the container takes, `{min, max}`, `max` a count or `:infinity`."
  @callback panes() :: {pos_integer(), pos_integer() | :infinity}

  @doc """
  The panes a container shows, of its resolved settings and its panes' names in order:
  a sublist of `names`, in order.
  """
  @callback shown(settings :: map(), names :: [String.t()]) :: [String.t()]

  @optional_callbacks panes: 0, shown: 2

  @max_depth 3
  @quiet [:print, :neutral]

  @doc """
  How deep surfaces nest through containers (spec/05 §5.4): a region's surface is at
  depth 1, and a pane one deeper than the surface its container sits on.

      iex> Macaw.Container.max_depth()
      3
  """
  @spec max_depth() :: pos_integer()
  def max_depth, do: @max_depth

  @doc false
  # The count of panes a container module takes: its `panes/0`, one or more without it.
  @spec counts(module()) :: {pos_integer(), pos_integer() | :infinity}
  def counts(module) do
    if exported?(module, :panes, 0), do: module.panes(), else: {1, :infinity}
  end

  @doc false
  # Whether a container module chooses its shown panes, `shown/2`: read once, when its
  # cell is validated (#414).
  @spec shows?(module()) :: boolean()
  def shows?(module), do: exported?(module, :shown, 2)

  @doc false
  # The panes a validated container cell shows for its settings in a mode: every pane in a
  # mode where nothing can open one, else its module's `shown/2` when it has one (`shows`,
  # read at validation), else the pane `open` names, else the first; always a sublist of
  # `names`, in order.
  @spec shown_names(map(), map(), [String.t()], atom()) :: [String.t()]
  def shown_names(_cell, _settings, names, mode) when mode in @quiet, do: names

  def shown_names(%{module: module, shows: shows}, settings, names, _mode) do
    picked =
      if shows,
        do: module.shown(settings, names),
        else: default_shown(settings, names)

    Enum.filter(names, &(&1 in picked))
  end

  defp default_shown(settings, names) do
    if Map.get(settings, "open") in names, do: [settings["open"]], else: Enum.take(names, 1)
  end

  defp exported?(module, function, arity),
    do: Code.ensure_loaded?(module) and function_exported?(module, function, arity)

  @doc """
  The panes a container cell shows now (spec/05 §5.2), in pane order: `{:ok, names}`.

  `validated` is the container's surface, validated, and `cell` the container cell's name.
  `opts`: `state:`, the surface's `%Macaw.State{}` (each state at its initial value when
  not given), at which its bound settings resolve as rendering resolves them; `mode:`,
  `:socketless` by default. In `:print` and `:neutral`, where nothing can open a pane,
  every pane shows. A pane not shown is never rendered, but it computes as any surface of
  the page does.

  Its faults, every one at once: a name no cell has, `{[:cell], {:unknown_cell, name}}`; a
  cell that isn't a container, `{[:cell], {:not_a_container, name}}`; a mode that is none,
  `{[:mode], {:enum, modes}}`; an unknown option, `:unknown_key`; a state of another
  surface, `{[:state], {:surface_mismatch, name}}`, or one that is no state, `{[:state],
  {:type, :state}}`; opts that aren't a keyword list, `{[], {:type, :keyword}}`.
  """
  @spec shown(Surface.Validated.t(), String.t(), keyword()) ::
          {:ok, [String.t()]} | {:error, [Fault.t(), ...]}
  def shown(%Surface.Validated{} = validated, cell, opts) when is_list(opts) do
    if Keyword.keyword?(opts),
      do: shown_judged(validated, cell, opts),
      else: {:error, [{[], {:type, :keyword}}]}
  end

  def shown(%Surface.Validated{}, _cell, _opts), do: {:error, [{[], {:type, :keyword}}]}

  defp shown_judged(validated, cell, opts) do
    unknown = for {key, _} <- opts, key not in [:state, :mode], do: {[key], :unknown_key}
    mode = Keyword.get(opts, :mode, :socketless)

    modes =
      if mode in Mode.all(), do: [], else: [{[:mode], {:enum, Mode.all()}}]

    container =
      case Map.fetch(validated.cells, cell) do
        {:ok, %{kind: :container, panes: [_ | _]} = built} -> {:ok, built}
        {:ok, _other} -> {:error, [{[:cell], {:not_a_container, cell}}]}
        :error -> {:error, [{[:cell], {:unknown_cell, cell}}]}
      end

    state = State.resolve(validated, Keyword.get(opts, :state))

    case Fault.sort(unknown ++ modes ++ faults(container) ++ faults(state)) do
      [] ->
        {:ok, built} = container
        {:ok, state} = state
        names = Enum.map(built.panes, & &1.name)
        {:ok, shown_names(built, Bound.settings(built, state.values), names, mode)}

      all ->
        {:error, all}
    end
  end

  defp faults({:ok, _value}), do: []
  defp faults({:error, faults}), do: faults

  @doc """
  A page surface rendered with its shown panes, depth first (spec/05 §5.2): `{:ok,
  markup}`, a safe value, or `{:error, faults}`, never a raise.

  `validated` is a validated page and `name` one of its surfaces, a region's or a pane's.
  For each container cell it fetches and renders each shown pane, **and no other**, with
  the pane's own state, its heading level one below the container's cells' and its width
  the container cell's declared width, then hands the markup to the container in
  `panes:` (`Macaw.Surface.cells/3`).

  `env` is `Macaw.Surface.fetch/2`'s and `render/3`'s, the same for every surface, with
  `states:`, `%{surface => %Macaw.State{}}`, each surface's state, at its initial values
  when not given. Its faults: a surface the page doesn't hold, `{[:name],
  {:unknown_surface, name}}`; `states:` that isn't a map, `{[:states], {:type, :map}}`; a
  state its surface refuses, at `[:states, surface | path]`; an env that isn't a keyword
  list, `{[], {:type, :keyword}}`; and an env `Macaw.Surface.readers/2` or `cells/3`
  refuses, at `[:surfaces, surface | path]`.
  """
  @spec render(Page.Validated.t(), String.t(), keyword()) ::
          {:ok, Phoenix.HTML.safe()} | {:error, [Fault.t(), ...]}
  def render(%Page.Validated{} = page, name, env) when is_list(env) do
    if Keyword.keyword?(env),
      do: render_judged(page, name, env),
      else: {:error, [{[], {:type, :keyword}}]}
  end

  def render(%Page.Validated{}, _name, _env), do: {:error, [{[], {:type, :keyword}}]}

  defp render_judged(page, name, env) do
    {states, env} = Keyword.pop(env, :states, %{})
    entry = Map.get(page.index.surfaces, name)

    faults =
      if(is_map(states) and not is_struct(states),
        do: [],
        else: [{[:states], {:type, :map}}]
      ) ++ if(entry, do: [], else: [{[:name], {:unknown_surface, name}}])

    case faults do
      [] -> rendered(page, entry, env, states)
      faults -> {:error, faults}
    end
  end

  # One surface: its state, the env judged once (`Macaw.Surface.Judged`), its fetch, then
  # each container's shown panes rendered first and handed to it. A surface with no state
  # given renders at the initial state its page built once.
  defp rendered(page, %{surface: name, validated: v}, env, states) do
    with {:ok, state} <- at(state(page, v, name, states), [:states, name], [:state]),
         judged =
           Judged.judge(
             v,
             env |> Keyword.delete(:panes) |> Keyword.put(:state, state),
             [:readers, :chrome, :cells]
           ),
         :ok <- at(judged.readers, [:surfaces, name]),
         fetched = Fetch.judged(v, judged),
         {:ok, panes} <- panes(page, v, state, env, states),
         judged = Judged.put_panes(judged, v, panes),
         {:ok, %{open: {:safe, open}, close: {:safe, close}}} <-
           at(Cells.judged_chrome(v, judged), [:surfaces, name]),
         {:ok, cells} <- at(Cells.judged_cells(v, v.order, fetched, judged), [:surfaces, name]) do
      {:ok, {:safe, open ++ [Enum.map(cells, &cell/1), close]}}
    end
  end

  defp state(page, v, name, states) do
    case Map.get(states, name) do
      nil -> Map.fetch!(page.index.initial, name)
      given -> State.resolve(v, given)
    end
  end

  # A cell's `div` around its component's render, as `Macaw.Surface.render/3` writes it.
  defp cell(%{module: module, kind: kind, classes: classes, instance: instance, assigns: assigns}) do
    [
      ~s(<div class="#{classes}" id="#{instance}">),
      module.render(kind, assigns) |> Phoenix.HTML.Safe.to_iodata(),
      "</div>"
    ]
  end

  # Each container cell's shown panes, rendered: `%{cell => %{pane => markup}}`.
  defp panes(page, v, state, env, states) do
    mode = Keyword.get(env, :mode, :socketless)

    Enum.reduce_while(v.order, {:ok, %{}}, fn cell, {:ok, acc} ->
      case Map.fetch!(v.cells, cell) do
        %{kind: :container, panes: [_ | _] = panes} = built ->
          names = Enum.map(panes, & &1.name)
          shown = shown_names(built, Bound.settings(built, state.values), names, mode)
          pane_env = pane_env(v, cell, env)

          case render_panes(page, v.surface.name, cell, panes, shown, pane_env, states) do
            {:ok, markup} -> {:cont, {:ok, Map.put(acc, cell, markup)}}
            {:error, faults} -> {:halt, {:error, faults}}
          end

        _other ->
          {:cont, {:ok, acc}}
      end
    end)
  end

  defp render_panes(page, surface, cell, panes, shown, env, states) do
    Enum.reduce_while(panes, {:ok, %{}}, fn pane, {:ok, acc} ->
      if pane.name in shown do
        entry = Map.fetch!(page.index.panes, {surface, cell, pane.name})

        case rendered(page, entry, env, states) do
          {:ok, markup} -> {:cont, {:ok, Map.put(acc, pane.name, markup)}}
          {:error, faults} -> {:halt, {:error, faults}}
        end
      else
        {:cont, {:ok, acc}}
      end
    end)
  end

  # A pane's env: the container's, with the heading level one below the container's cells'
  # and the width the container cell's declared width.
  defp pane_env(v, cell, env) do
    {layout, options} = v.layout
    place = Map.fetch!(v.surface.cells, cell).place
    level = Keyword.get(env, :heading_level, 2)
    level = if v.surface.title, do: level + 1, else: level

    {width, _height} =
      layout.size(
        place,
        options,
        Keyword.get(env, :width, 1200),
        Keyword.get(env, :row_height, 64)
      )

    env
    |> Keyword.drop([:state, :panes])
    |> Keyword.put(:heading_level, min(level + 1, 6))
    |> Keyword.put(:width, width)
  end

  defp at(result, prefix, strip \\ [])
  defp at({:ok, _value} = ok, _prefix, _strip), do: ok
  defp at(:ok, _prefix, _strip), do: :ok

  defp at({:error, faults}, prefix, strip) do
    n = length(strip)

    {:error,
     for {path, reason} <- faults do
       rest = if Enum.take(path, n) == strip, do: Enum.drop(path, n), else: path
       {prefix ++ rest, reason}
     end}
  end
end
