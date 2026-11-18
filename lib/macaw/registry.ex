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
  """

  alias Macaw.Component.Package
  alias Macaw.Layers.{Fault, Names}

  @enforce_keys [:packages, :components, :layouts]
  defstruct [:packages, :components, :layouts, templates: %{}, layers: %{}, presets: %{}]

  @type t :: %__MODULE__{
          packages: [module()],
          components: %{String.t() => module()},
          layouts: %{String.t() => module()},
          templates: %{String.t() => Macaw.Template.t()},
          layers: %{String.t() => Macaw.Template.Layer.t()},
          presets: %{String.t() => Macaw.Preset.t()}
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
  """
  @spec new([module()], keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(packages, opts \\ []) when is_list(packages) and is_list(opts) do
    packages = Enum.uniq(packages)
    {layouts, layout_faults} = build_layouts(Keyword.get(opts, :layouts, []))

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

    case Fault.sort(faults ++ duplicates ++ layout_faults ++ template_faults ++ unknown_component) do
      [] ->
        {:ok,
         %__MODULE__{
           packages: packages,
           components: components,
           layouts: layouts,
           templates: templates,
           layers: layers,
           presets: for({:preset, p, _m, _pkg} <- presets, into: %{}, do: {p.name, p})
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
      "the registry can't be built:\n" <> Enum.map_join(faults, "\n", &("  " <> Fault.format(&1)))

  @doc """
  The registry a configuration names (spec/12 §1.1): `packages:`, `Macaw.Builtin` first and
  always, and `layouts:`: `{:ok, registry}` or every fault, as `new/2` gives them. It reads
  only the keyword list it is given. A host keeps its configuration where it keeps its own,
  and builds its registry from it once, at boot, with `from_config!/1`:

      registry = Macaw.Registry.from_config!(Application.fetch_env!(:my_app, :macaw))

  `from_config([])` is the built-in registry, what `Macaw.Surface.show/2` validates against
  when it is given no `registry:`.
  """
  @spec from_config(keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def from_config(config) when is_list(config) do
    packages = [Macaw.Builtin | List.wrap(Keyword.get(config, :packages, []))]
    new(packages, layouts: Keyword.get(config, :layouts, []))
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
