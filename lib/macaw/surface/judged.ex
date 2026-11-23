defmodule Macaw.Surface.Judged do
  @moduledoc false
  # An env judged once (spec/06 §3.5, §3.6, #412): its defaults merged, its keys checked
  # once for one given twice (#385), its values judged as fetching and as rendering read
  # them, its state resolved, and the env every cell's context is built from (the link
  # builder and the viewer's preferences put in) and the cells' heading level built from
  # it, once. Fetching, the readers, the chrome and the cells each read their own judgment
  # of it, so `render/2` judges its env once for its fetch and its render.
  #
  # Each judgment is `:ok` or `{:error, faults}`, each fault once, as its reader alone
  # judged them before: the chrome judges the heading level; the readers need the ceiling
  # and judge every value fetching reads; the cells judge what a cell's context reads, the
  # values and the panes. The readers and the cells resolve the state, so a state they
  # can't render at is their fault; the chrome reads it for the viewer's theme alone, and a
  # state it can't resolve is no fault of its own: it renders with no theme class.
  #
  # The viewer's `theme` preference is resolved once a state is (`Macaw.Surface.Theme`):
  # `theme` the registry's theme it names, put into the env as `:theme` so every cell's
  # context carries it, or `nil` unset or unknown, and `theme_faults` its one fault, an
  # unknown name, which falls back to the env's own theme.

  alias Macaw.State
  alias Macaw.Surface.{Cells, Env, Theme, Validated}

  # Fetching's defaults and rendering's, which share the sizes.
  @defaults [
    viewer: nil,
    timeout: 5_000,
    mode: :socketless,
    heading_level: 2,
    width: 1200,
    row_height: 64
  ]

  @doc false
  # The defaults an env is judged with.
  @spec defaults() :: keyword()
  def defaults, do: @defaults

  @enforce_keys [:env, :level, :chrome, :readers, :cells]
  defstruct [
    :env,
    :level,
    :state,
    :chrome,
    :readers,
    :cells,
    :theme,
    cell_faults: [],
    theme_faults: [],
    resolved: :unread
  ]

  @type judgment :: :ok | {:error, [Macaw.Layers.Fault.t(), ...]}
  @type t :: %__MODULE__{
          env: keyword(),
          level: pos_integer() | nil,
          state: State.t() | nil,
          chrome: judgment() | nil,
          readers: judgment() | nil,
          cells: judgment() | nil,
          theme: Macaw.Layers.Theme.t() | nil,
          cell_faults: [Macaw.Layers.Fault.t()],
          theme_faults: [Macaw.Layers.Fault.t()],
          resolved: {:ok, State.t()} | {:error, [Macaw.Layers.Fault.t(), ...]} | :unread
        }

  @doc false
  # A keyword list `env` judged for `validated`, for the readers of it `wanted` names (a
  # judgment not wanted is `nil`); `env` holds the defaults, and the link builder and the
  # preferences once a state resolves. The state is resolved only for a wanted reader of
  # it the env's values pass.
  @spec judge(Validated.t(), keyword(), [:chrome | :readers | :cells]) :: t()
  def judge(%Validated{} = validated, env, wanted) when is_list(env) and is_list(wanted) do
    env = Keyword.merge(@defaults, env)
    duplicates = Env.duplicate_faults(env)
    fetching = Env.fetch_faults(env)
    rendering = Env.render_faults(env)
    now = required(env, :now)

    chrome = duplicates ++ for({[:heading_level], _reason} = f <- rendering, do: f)

    readers = sorted(required(env, :ceiling) ++ now ++ duplicates ++ fetching ++ rendering)

    cells =
      sorted(
        now ++
          duplicates ++
          rendering ++
          for({[key], _reason} = f <- fetching, key in [:now, :width, :row_height], do: f) ++
          values_faults(Keyword.get(env, :values, %{})) ++
          legal_faults(Keyword.fetch(env, :legal)) ++
          panes_faults(validated, Keyword.get(env, :panes, %{}))
      )

    env = legal(env)

    resolved =
      if (:readers in wanted and readers == []) or (:cells in wanted and cells == []) or
           (:chrome in wanted and duplicates == []),
         do: State.resolve(validated, Keyword.get(env, :state)),
         else: :unread

    {env, level, state, {theme, theme_faults}} =
      case resolved do
        {:ok, state} ->
          {env, level} = Cells.context_env(validated, env, state)
          {env, level, state, Theme.chosen(validated, state.values)}

        _other ->
          {env, nil, nil, {nil, []}}
      end

    %__MODULE__{
      env: env,
      level: level,
      state: state,
      chrome: if(:chrome in wanted, do: judgment(chrome, :ok)),
      readers: if(:readers in wanted, do: judgment(readers, resolved)),
      cells: if(:cells in wanted, do: judgment(cells, resolved)),
      theme: theme,
      cell_faults: cells,
      theme_faults: theme_faults,
      resolved: resolved
    }
  end

  @doc false
  # The judgment with `panes` handed in its env (spec/05 §5.2), as if the env had given
  # them: the cells' judgment again with the panes' faults, the rest as it was. A container
  # renders its panes after its surface is fetched, so it hands them in here, judging the
  # env once (#414).
  @spec put_panes(t(), Validated.t(), map()) :: t()
  def put_panes(%__MODULE__{} = judged, %Validated{} = validated, panes) do
    faults = sorted(judged.cell_faults ++ panes_faults(validated, panes))

    %{
      judged
      | env: Keyword.put(judged.env, :panes, panes),
        cells: judgment(faults, judged.resolved),
        cell_faults: faults
    }
  end

  defp required(env, key),
    do: if(Keyword.has_key?(env, key), do: [], else: [{[key], :required}])

  defp sorted(faults), do: faults |> Enum.uniq() |> Enum.sort()

  # A judgment: its faults, else the state's.
  defp judgment([], {:ok, _state}), do: :ok
  defp judgment([], :ok), do: :ok
  defp judgment([], {:error, faults}), do: {:error, faults}
  defp judgment(faults, _resolved), do: {:error, faults}

  # The legal values a render offers its controls (spec/05 §6.7), as `apply/3` takes them:
  # a map of a state's name to a set or a list.
  defp legal_faults(:error), do: []

  defp legal_faults({:ok, legal}) do
    case Macaw.State.Apply.options(legal: legal) do
      {:ok, _scopes, _legal} -> []
      {:error, faults} -> faults
    end
  end

  # The env's legal values each a set, as `apply/3` spells a list into one, so a render
  # offers each value once; an env whose `legal:` is refused is left as it was.
  defp legal(env) do
    with {:ok, legal} <- Keyword.fetch(env, :legal),
         {:ok, _scopes, sets} <- Macaw.State.Apply.options(legal: legal) do
      Keyword.put(env, :legal, sets)
    else
      _absent_or_refused -> env
    end
  end

  defp values_faults(%{} = values) when not is_struct(values), do: []
  defp values_faults(_values), do: [{[:values], {:type, :map}}]

  # The panes a host hands (spec/05 §5.2): by container cell, each pane's markup, a safe
  # value, every fault at once.
  defp panes_faults(validated, %{} = panes) when not is_struct(panes) do
    for {cell, given} <- panes, fault <- cell_panes_faults(validated, cell, given), do: fault
  end

  defp panes_faults(_validated, _panes), do: [{[:panes], {:type, :map}}]

  defp cell_panes_faults(validated, cell, given) do
    case Map.fetch(validated.cells, cell) do
      {:ok, %{kind: :container, panes: [_ | _] = panes}} when is_map(given) ->
        names = Enum.map(panes, & &1.name)

        for {pane, markup} <- given,
            fault <- [
              pane not in names && {[:panes, cell, pane], {:unknown_pane, pane}},
              (pane in names and not match?({:safe, _}, markup)) &&
                {[:panes, cell, pane], {:type, :safe}}
            ],
            fault,
            do: fault

      {:ok, %{kind: :container, panes: [_ | _]}} ->
        [{[:panes, cell], {:type, :map}}]

      _other ->
        [{[:panes, cell], {:not_a_container, cell}}]
    end
  end
end
