defmodule Macaw.Surface.Theme do
  @moduledoc false
  # The theme a render applies (spec/03 §1.7.3, spec/06 §3.6, spec/11 §1): the viewer's
  # `theme` preference, resolved by name among the themes of the registry the surface was
  # validated against (`Validated`'s `themes`). Unset, a render is what it always was: the
  # env's `theme:`, else the default theme, and no theme class. A name the registry
  # doesn't hold is a fault, `{[:state, "theme"], {:unknown_theme, name}}`, and the render
  # falls back as if it were unset. A preference is judged a name when it is written, but
  # which themes a host offers is its registry's, so only rendering can tell.

  alias Macaw.Component.Stylesheet
  alias Macaw.Layers.Theme
  alias Macaw.Layers.Theme.Sheet
  alias Macaw.Layers.Fault
  alias Macaw.Surface.{Env, Judged, Validated}

  @doc false
  # The viewer's chosen theme from a resolved state's values, and its fault: `{nil, []}`
  # unset, `{theme, []}` for a name the registry holds, `{nil, [fault]}` for one it doesn't.
  @spec chosen(Validated.t(), map()) :: {Theme.t() | nil, [Macaw.Layers.Fault.t()]}
  def chosen(%Validated{themes: themes}, values) do
    case Map.get(values, "theme") do
      nil ->
        {nil, []}

      name ->
        case Map.fetch(themes, name) do
          {:ok, theme} -> {theme, []}
          :error -> {nil, [{[:state, "theme"], {:unknown_theme, name}}]}
        end
    end
  end

  @doc false
  # The class that scopes a theme's custom properties, `mw-theme-<name>` with `_` as `-`
  # (macaw_layers spec/04 §6). A registry's themes are named in words, so it is safe.
  @spec class(Theme.t()) :: String.t()
  def class(%Theme{name: name}), do: "mw-theme-" <> String.replace(name, "_", "-")

  @doc false
  # A theme's stylesheet, its rule (`Sheet.rule/1`) at its content address: `{:ok, {path,
  # css}}`, or the rule's faults under `[:theme]` for a theme written by hand.
  @spec stylesheet(Theme.t()) ::
          {:ok, {String.t(), String.t()}} | {:error, [Macaw.Layers.Fault.t(), ...]}
  def stylesheet(%Theme{} = theme) do
    case Sheet.rule(theme) do
      {:ok, css} -> {:ok, {Stylesheet.path(css), css}}
      {:error, faults} -> {:error, for({path, reason} <- faults, do: {[:theme | path], reason})}
    end
  end

  @doc false
  # What a render of `env` applies (`Macaw.Surface.theme/2`): the theme every cell renders
  # in, its class on the surface (`nil` with no theme chosen), its stylesheet for the
  # page's link, and the viewer's theme's fault. The state is resolved as the cells resolve
  # it, so a state it can't render at is its fault.
  @spec applied(Validated.t(), keyword()) :: {:ok, map()} | {:error, [Fault.t(), ...]}
  def applied(%Validated{} = validated, env) when is_list(env) do
    if Keyword.keyword?(env),
      do: judged(validated, env),
      else: {:error, [{[], {:type, :keyword}}]}
  end

  def applied(%Validated{}, _env), do: {:error, [{[], {:type, :keyword}}]}

  defp judged(validated, env) do
    given =
      Env.duplicate_faults(env) ++ for({[:theme | _], _} = f <- Env.render_faults(env), do: f)

    judged = Judged.judge(validated, env, [:chrome])

    with [] <- given,
         {:ok, _state} <- judged.resolved,
         theme = Keyword.get_lazy(judged.env, :theme, &Theme.default/0),
         {:ok, sheet} <- stylesheet(theme) do
      {:ok,
       %{
         theme: theme,
         class: judged.theme && class(judged.theme),
         stylesheet: sheet,
         faults: judged.theme_faults
       }}
    else
      [_ | _] = faults -> {:error, Fault.sort(faults)}
      {:error, faults} -> {:error, faults}
    end
  end
end
