defmodule Macaw.Registry do
  @moduledoc """
  A host's registry of components and layouts (spec/12 §1.1): built from the packages the
  host enables and the layouts it adds, and nothing else.

      registry = Macaw.Registry.new!([Macaw.Builtin])
      {:ok, Macaw.Builtin.Table} = Macaw.Registry.component(registry, "macaw.table")

  Closed by default: `new([])` holds nothing, and a component whose package isn't listed is
  unknown though its module is loaded. Names are matched by spelling; no atom is made from a
  document's name. Two components of one name across packages fail at boot, naming both.

  Layouts (`Macaw.Layout`) are closed the same way: a registry holds the built-in layouts
  (`Macaw.Layout.builtins/0`) and the ones `layouts:` lists, and nothing else.

  Templates and layers (spec/06 §2.4) are its packages' members too: a member answering
  `__template__/0` is a template and one answering `__layer__/0` a layer, each built as
  the registry is, so a template that doesn't build fails the boot. So are presets (spec/07
  §1): a member answering `__preset__/0` is a preset, a fragment of one component's settings.

  Themes (spec/12 §1.1, spec/11 §1) are closed the same way: a registry holds the built-in
  themes (`"default"`, `"dark"`, `"color_safe"` and `"print"`) and the ones `themes:` lists,
  each a `%Macaw.Layers.Theme{}`, by name, and nothing else. A surface's `theme` preference
  renders in the theme of its name here.
  """

  alias Macaw.Component.Package
  alias Macaw.Base.{Fault, Names}
  alias Macaw.Layers.{Color, Theme}

  @enforce_keys [:packages, :components, :layouts]
  defstruct [
    :packages,
    :components,
    :layouts,
    templates: %{},
    layers: %{},
    presets: %{},
    themes: %{}
  ]

  @type t :: %__MODULE__{
          packages: [module()],
          components: %{String.t() => module()},
          layouts: %{String.t() => module()},
          templates: %{String.t() => Macaw.Template.t()},
          layers: %{String.t() => Macaw.Template.Layer.t()},
          presets: %{String.t() => Macaw.Preset.t()},
          themes: %{String.t() => Theme.t()}
        }

  @doc """
  The registry of the listed packages: `{:ok, registry}`, or every fault at once, a
  package's own at `[package]` and a name two packages share as `{:duplicate, name,
  [{module, package}, {module, package}]}`.

  `layouts:` the layouts the host adds to the built-in ones, each a module implementing
  `Macaw.Layout`: one that doesn't is `:not_a_layout` at `[:layouts, module]`, and a
  layout name two of them share, or one shares with a built-in, is
  `{:duplicate_layout, name, [module, module]}` at `[:layouts]`.

  A package's templates and layers are built from its members: one that doesn't build has
  its faults at `[package, module | path]`; a name two templates or layers share is
  `{:duplicate_template, name, [{module, package}, …]}`; a layer on a template no listed
  package provides is `{:unknown_template, name}` at `[package, module, :on]`, and a
  template's `print:` naming no layer on it `{:unknown_layer, name}` at
  `[package, module, :print]`. A preset is built from its member as a template is; a name
  two presets share is `{:duplicate_preset, name, [{module, package}, …]}`, and a preset of
  a component no listed package provides `{:unknown_component, name}` at `[package, module,
  :component]`.

  `themes:` the themes the host adds to the built-in ones, each a `%Macaw.Layers.Theme{}`
  whose name is lower-case words, so its class and its stylesheet can't be broken out of:
  one that isn't a theme is `{:type, :theme}` at `[:themes, i]`, one whose name isn't
  words `{:type, :word}` at `[:themes, i, :name]`, and a name two of them share, or one
  shares with a built-in, `{:duplicate_theme, name}` at `[:themes]`. Themes that aren't a
  list are `{[:themes], {:type, :list}}`.
  """
  @spec new([module()], keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(packages, opts \\ []) when is_list(packages) and is_list(opts) do
    packages = Enum.uniq(packages)
    {layouts, layout_faults} = build_layouts(Keyword.get(opts, :layouts, []))
    {themes, theme_faults} = build_themes(Keyword.get(opts, :themes, []))

    # Each package's entries and faults in package order, gathered in one pass.
    {entries, faults} =
      packages
      |> Enum.map(fn package ->
        case Package.components(package) do
          {:ok, components} -> {for(c <- components, do: {c.name, c.module, package}), []}
          {:error, own} -> {[], for({path, reason} <- own, do: {[package | path], reason})}
        end
      end)
      |> Enum.unzip()

    {entries, faults} = {Enum.concat(entries), Enum.concat(faults)}

    duplicates =
      for {name, [_, _ | _] = same} <-
            Enum.group_by(entries, &elem(&1, 0), &{elem(&1, 1), elem(&1, 2)}),
          do: {[], {:duplicate, name, same}}

    {templates, layers, presets, template_faults} = Macaw.Registry.Templates.build(packages)
    components = Map.new(entries, fn {name, module, _package} -> {name, module} end)

    # A preset holds one component's settings: that component must be the registry's.
    unknown_component =
      for {:preset, preset, module, package} <- presets,
          not Map.has_key?(components, preset.component),
          do: {[package, module, :component], {:unknown_component, preset.component}}

    all = faults ++ duplicates ++ layout_faults ++ theme_faults ++ template_faults

    case Fault.sort(all ++ unknown_component) do
      [] ->
        {:ok,
         %__MODULE__{
           packages: packages,
           components: components,
           layouts: layouts,
           templates: templates,
           layers: layers,
           presets: for({:preset, p, _m, _pkg} <- presets, into: %{}, do: {p.name, p}),
           themes: themes
         }}

      all ->
        {:error, all}
    end
  end

  # The built-in layouts and the host's, by name: every module a layout, every name once.
  defp build_layouts(added) when is_list(added) do
    added = Enum.uniq(added)
    not_layouts = for m <- added, not layout?(m), do: {[:layouts, m], :not_a_layout}
    modules = Macaw.Layout.builtins() ++ Enum.filter(added, &layout?/1)

    duplicates =
      for {name, [_, _ | _] = same} <- Enum.group_by(modules, & &1.name()),
          do: {[:layouts], {:duplicate_layout, name, same}}

    {Map.new(modules, &{&1.name(), &1}), not_layouts ++ duplicates}
  end

  defp build_layouts(other), do: {%{}, [{[:layouts], {:not_a_list, other}}]}

  # The built-in themes, by name: what every registry holds.
  @builtin_themes ~w(default dark color_safe print)

  # The built-in themes and the host's, by name: every entry a theme of a word's name,
  # every name once.
  defp build_themes(added) when is_list(added) do
    judged =
      added
      |> Enum.with_index()
      |> Enum.map(fn
        {%Theme{name: name} = theme, i} ->
          if is_binary(name) and Color.name?(name),
            do: {:ok, theme},
            else: {:error, {[:themes, i, :name], {:type, :word}}}

        {_other, i} ->
          {:error, {[:themes, i], {:type, :theme}}}
      end)

    themes =
      for(name <- @builtin_themes, do: Theme.builtin(name)) ++ for({:ok, t} <- judged, do: t)

    duplicates =
      for {name, [_, _ | _]} <- Enum.group_by(themes, & &1.name),
          do: {[:themes], {:duplicate_theme, name}}

    {Map.new(themes, &{&1.name, &1}), for({:error, fault} <- judged, do: fault) ++ duplicates}
  end

  defp build_themes(_other), do: {%{}, [{[:themes], {:type, :list}}]}

  # A layout exports every callback of `Macaw.Layout`.
  defp layout?(module) do
    is_atom(module) and Code.ensure_loaded?(module) and
      Enum.all?(Macaw.Layout.callbacks(), fn {f, a} ->
        function_exported?(module, f, a)
      end)
  end

  @doc "The registry of the listed packages, or an `ArgumentError` with every fault: a host's boot."
  @spec new!([module()], keyword()) :: t()
  def new!(packages, opts \\ []) do
    case new(packages, opts) do
      {:ok, registry} -> registry
      {:error, faults} -> raise ArgumentError, unbuilt(faults)
    end
  end

  defp unbuilt(faults),
    do:
      "the registry can't be built:\n" <>
        Enum.map_join(faults, "\n", fn fault ->
          "  " <> Fault.format(fault, words: &Macaw.Layers.Words.words/1)
        end)

  @doc """
  The registry a configuration names (spec/12 §1.1): `packages:`, `Macaw.Builtin` first and
  always, `layouts:` and `themes:`: `{:ok, registry}` or every fault, as `new/2` gives
  them. It reads
  only the keyword list it is given. A host keeps its configuration where it keeps its own,
  and builds its registry from it once, at boot, with `from_config!/1`:

      registry = Macaw.Registry.from_config!(Application.fetch_env!(:my_app, :macaw))

  `from_config([])` is the built-in registry, what `Macaw.Surface.show/2` validates against
  when it is given no `registry:`.
  """
  @spec from_config(keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def from_config(config) when is_list(config) do
    packages = [Macaw.Builtin | List.wrap(Keyword.get(config, :packages, []))]

    new(packages,
      layouts: Keyword.get(config, :layouts, []),
      themes: Keyword.get(config, :themes, [])
    )
  end

  @doc "`from_config/1`, or an `ArgumentError` with every fault: a host's boot."
  @spec from_config!(keyword()) :: t()
  def from_config!(config) do
    case from_config(config) do
      {:ok, registry} -> registry
      {:error, faults} -> raise ArgumentError, unbuilt(faults)
    end
  end

  @doc "A component by name, a string or an atom read as its spelling: `{:ok, module}` or `:error`."
  @spec component(t(), String.t() | atom()) :: {:ok, module()} | :error
  def component(%__MODULE__{components: components}, name) do
    case Names.name(name) do
      spelled when is_binary(spelled) -> Map.fetch(components, spelled)
      _ -> :error
    end
  end

  @doc "A layout by name, a string or an atom read as its spelling: `{:ok, module}` or `:error`."
  @spec layout(t(), String.t() | atom()) :: {:ok, module()} | :error
  def layout(%__MODULE__{layouts: layouts}, name) do
    case Names.name(name) do
      spelled when is_binary(spelled) -> Map.fetch(layouts, spelled)
      _ -> :error
    end
  end

  @doc "A template by name, a string or an atom read as its spelling: `{:ok, template}` or `:error`."
  @spec template(t(), String.t() | atom()) :: {:ok, Macaw.Template.t()} | :error
  def template(%__MODULE__{templates: templates}, name), do: by_name(templates, name)

  @doc "A layer by name, a string or an atom read as its spelling: `{:ok, layer}` or `:error`."
  @spec layer(t(), String.t() | atom()) :: {:ok, Macaw.Template.Layer.t()} | :error
  def layer(%__MODULE__{layers: layers}, name), do: by_name(layers, name)

  defp by_name(map, name) do
    case Names.name(name) do
      spelled when is_binary(spelled) -> Map.fetch(map, spelled)
      _ -> :error
    end
  end

  @doc """
  A preset by name, a string or an atom read as its spelling: `{:ok, preset}` or `:error`
  (spec/07 §1). A package's presets are its members answering `__preset__/0`.
  """
  @spec preset(t(), String.t() | atom()) :: {:ok, Macaw.Preset.t()} | :error
  def preset(%__MODULE__{presets: presets}, name), do: by_name(presets, name)

  @doc "Every preset, `{name, preset}`, in name order."
  @spec presets(t()) :: [{String.t(), Macaw.Preset.t()}]
  def presets(%__MODULE__{presets: presets}), do: Enum.sort(presets)

  @doc """
  A theme by name, a string or an atom read as its spelling: `{:ok, theme}` or `:error`
  (spec/12 §1.1). A registry holds the built-in themes and the host's `themes:`.

      iex> {:ok, theme} = Macaw.Registry.theme(Macaw.Registry.from_config!([]), :dark)
      iex> theme.name
      "dark"
  """
  @spec theme(t(), String.t() | atom()) :: {:ok, Theme.t()} | :error
  def theme(%__MODULE__{themes: themes}, name), do: by_name(themes, name)

  @doc "Every theme, `{name, theme}`, in name order."
  @spec themes(t()) :: [{String.t(), Theme.t()}]
  def themes(%__MODULE__{themes: themes}), do: Enum.sort(themes)

  @doc "Every template, `{name, template}`, in name order."
  @spec templates(t()) :: [{String.t(), Macaw.Template.t()}]
  def templates(%__MODULE__{templates: templates}), do: Enum.sort(templates)

  @doc "Every layer, `{name, layer}`, in name order."
  @spec layers(t()) :: [{String.t(), Macaw.Template.Layer.t()}]
  def layers(%__MODULE__{layers: layers}), do: Enum.sort(layers)

  @doc "Every layout, `{name, module}`, in name order."
  @spec layouts(t()) :: [{String.t(), module()}]
  def layouts(%__MODULE__{layouts: layouts}), do: Enum.sort(layouts)

  @doc "Every component, `{name, module}`, in name order."
  @spec components(t()) :: [{String.t(), module()}]
  def components(%__MODULE__{components: components}), do: Enum.sort(components)

  @doc "The packages, as given, each once."
  @spec packages(t()) :: [module()]
  def packages(%__MODULE__{packages: packages}), do: packages

  @doc "Every hook of the registry's packages (`Macaw.Component.Package.hooks/1`)."
  @spec hooks(t()) :: {:ok, map()} | {:error, [Fault.t(), ...]}
  def hooks(%__MODULE__{packages: packages}), do: Package.hooks(packages)
end
