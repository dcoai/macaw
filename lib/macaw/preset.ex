defmodule Macaw.Preset do
  @moduledoc """
  A preset: a fragment of one component's settings, kept in the library and referenced
  by name (spec/07 §1). `%Macaw.Preset{name, component, settings, doc}`.

    * `name`, its name: lower-case words joined by `_`, optionally qualified by its
      package's prefix with `.` (`"ops.dense_table"`); required;
    * `component`, the name of the component whose settings it holds; required;
    * `settings`, its settings by parameter name, each the term it is, a binding to state
      `{:state, name}` among them; `%{}` by default;
    * `doc`, a line for a person, or `nil`.

  A configured component is one fragment stack, macaw_layers' cascade
  (`Macaw.Layers.Fragment.stack/2`): the component's defaults, then the preset, then the
  cell's own settings, the higher layer's value replacing the lower's whole, setting by
  setting. A cell that carries its settings inline is the same stack without the middle
  layer, so both validate the same way and `explain/1` answers which layer set each value.

  A package's presets are its members answering `__preset__/0`, a keyword list or a map
  of a preset's keys, which the registry builds at boot (`Macaw.Registry.preset/2`):

      defmodule MyApp.DenseTable do
        def __preset__,
          do: [name: "dense_table", component: "macaw.table", settings: %{"order" => "desc"}]
      end

  Names are strings, read once here; an atom is read as its spelling, and no atom is made
  from one.

      iex> {:ok, preset} = Macaw.Preset.new(name: :dense_table, component: "macaw.table", settings: %{order: "desc"})
      iex> {preset.name, preset.settings}
      {"dense_table", %{"order" => "desc"}}
      iex> Macaw.Preset.stack(preset, %{"sort" => "v"})
      %{"order" => "desc", "sort" => "v"}
  """

  @behaviour Macaw.Layers.Fragment

  alias Macaw.Base.{Fault, Names}
  alias Macaw.Layers.Fragment

  @enforce_keys [:name, :component]
  defstruct name: nil, component: nil, settings: %{}, doc: nil

  @type t :: %__MODULE__{
          name: String.t(),
          component: String.t(),
          settings: %{String.t() => term()},
          doc: String.t() | nil
        }

  @typedoc "A layer of a cell's settings stack: `:defaults`, `{:preset, name}` or `:cell`."
  @type layer :: :defaults | {:preset, String.t()} | :cell

  @keys [:name, :component, :settings, :doc]
  @name ~r/\A[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)*\z/

  @doc """
  A preset from a keyword list or a map with atom keys: `{:ok, preset}` or every fault at
  once, by path from the preset. A missing `name` or `component` is `:required` there, and
  one that isn't a name `{:type, :name}`; `settings` that aren't a map `{[:settings],
  {:type, :map}}`, a setting's name that isn't one `{:type, :name}` at `[:settings,
  name]`; a `doc` that isn't a string `{:type, :string}`; another key `:unknown_key`.
  Whether the settings are the component's to take is judged where the preset is stacked
  into a cell, with the cell's own settings over it.
  """
  @spec new(keyword() | map()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs), do: new(Map.new(attrs)), else: {:error, [{[], {:type, :map}}]}
  end

  def new(%{} = attrs) when not is_struct(attrs) do
    unknown = for key <- Map.keys(attrs), key not in @keys, do: {[key], :unknown_key}
    {name, n} = name(attrs, :name)
    {component, c} = name(attrs, :component)
    {settings, s} = settings(Map.get(attrs, :settings, %{}))

    d =
      case Map.get(attrs, :doc) do
        doc when is_binary(doc) or is_nil(doc) -> []
        _other -> [{[:doc], {:type, :string}}]
      end

    case Fault.sort(unknown ++ n ++ c ++ s ++ d) do
      [] ->
        {:ok,
         %__MODULE__{
           name: name,
           component: component,
           settings: settings,
           doc: Map.get(attrs, :doc)
         }}

      faults ->
        {:error, faults}
    end
  end

  def new(_other), do: {:error, [{[], {:type, :map}}]}

  defp name(attrs, key) do
    case Map.fetch(attrs, key) do
      :error ->
        {nil, [{[key], :required}]}

      {:ok, given} ->
        spelled = Names.name(given)

        if is_binary(spelled) and Regex.match?(@name, spelled),
          do: {spelled, []},
          else: {nil, [{[key], {:type, :name}}]}
    end
  end

  defp settings(%{} = settings) when not is_struct(settings) do
    Enum.reduce(settings, {%{}, []}, fn {key, value}, {acc, faults} ->
      case Names.name(key) do
        name when is_binary(name) and name != "" -> {Map.put(acc, name, value), faults}
        _other -> {acc, faults ++ [{[:settings, key], {:type, :name}}]}
      end
    end)
  end

  defp settings(_other), do: {%{}, [{[:settings], {:type, :map}}]}

  @doc false
  # Whether a term is a name a preset may have: lower-case words joined by `_`, optionally
  # qualified with `.`; a cell's `preset` is judged by it.
  @spec name?(term()) :: boolean()
  def name?(name), do: is_binary(name) and Regex.match?(@name, name)

  @doc """
  A cell's own settings stacked over the preset (spec/07 §1): one cascade, the cell's
  value replacing the preset's whole, setting by setting. `nil` for no preset is the
  cell's settings alone, as inline settings are.

      iex> {:ok, preset} = Macaw.Preset.new(name: "wide", component: "macaw.table", settings: %{"order" => "desc", "sort" => "t"})
      iex> Macaw.Preset.stack(preset, %{"sort" => "v"})
      %{"order" => "desc", "sort" => "v"}
      iex> Macaw.Preset.stack(nil, %{"sort" => "v"})
      %{"sort" => "v"}
  """
  @spec stack(t() | nil, map()) :: map()
  def stack(nil, settings) when is_map(settings), do: settings

  def stack(%__MODULE__{settings: preset}, settings) when is_map(settings),
    do: Fragment.stack(__MODULE__, [preset, settings])

  @doc """
  The layers of a configured component's settings, lowest first (spec/07 §1): its
  defaults, the preset's settings when it has one, and the cell's own, each
  `{layer, settings}`. `defaults` is the component's parameters' defaults by name, as
  `Macaw.Component.parameters/1` gives them.
  """
  @spec layers(map(), t() | nil, map()) :: [{layer(), map()}, ...]
  def layers(defaults, preset, settings) do
    middle = if preset, do: [{{:preset, preset.name}, preset.settings}], else: []
    [{:defaults, defaults}] ++ middle ++ [{:cell, settings}]
  end

  @doc """
  Which layer set each setting of a stack (spec/07 §1): one entry per setting, in name
  order, `%{path: [param], value, layer, overrode}`, `layer` the layer that set it and
  `overrode` the layers it set it over, lowest first. It is macaw_layers' `explain`
  (`Macaw.Layers.Fragment.explain/2`) over the stack's own cascade, so it cannot drift
  from it.

      iex> {:ok, preset} = Macaw.Preset.new(name: "wide", component: "macaw.table", settings: %{"order" => "desc"})
      iex> Macaw.Preset.explain(Macaw.Preset.layers(%{"order" => "asc"}, preset, %{}))
      [%{path: ["order"], value: "desc", layer: {:preset, "wide"}, overrode: [:defaults]}]
  """
  @spec explain([{layer(), map()}]) :: [map()]
  def explain(layers) when is_list(layers), do: Fragment.explain(__MODULE__, layers)

  # -- the fragment type: a component's settings, each replaced whole ----------------------

  @impl Fragment
  def root, do: :settings

  @impl Fragment
  def key(:settings, _param), do: %{merge: :override}
  def key(_kind, _key), do: nil

  @impl Fragment
  def kinds, do: [:settings]

  @impl Fragment
  def wrapper(_key), do: nil

  @impl Fragment
  def place(:settings, contribution, _key), do: {:ok, contribution}
end
