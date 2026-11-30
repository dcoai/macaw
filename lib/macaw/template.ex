defmodule Macaw.Template do
  @moduledoc """
  A template (spec/06 §2.2): `%Macaw.Template{name, regions, order, layout, params,
  print}`, a registered, named arrangement of regions.

    * `name`, its name, lower-case words joined by `_`;
    * `regions`, its `%Macaw.Region{}`s by name, and `order`, their DOM order, the order
      they were given in;
    * `layout`, where its regions sit on the screen: `:stack`, one column in their order,
      or `{:areas, options}`, the areas layout's template naming regions;
    * `params`, its options by name, each a parameter (`Macaw.Data.Parameter`);
    * `print`, the name of its own print layer, or `nil` for the automatic one.

  Templates and layers are written in code and registered by their package:

      defmodule MyApp.Site do
        use Macaw.Template

        template :site do
          region :header, role: :banner
          region :main, role: :main, fillable: true
          param :sidebar, values: [:shown, :hidden], default: :shown
        end
      end

  `stack/2` stacks a template and its layers through macaw_layers' fragment kernel, and
  validates the result whole; `explain/1` says which layer set each value and which masks
  dropped what.
  """

  alias Macaw.Data.Parameter
  alias Macaw.Layers.{Fault, Names}
  alias Macaw.{Region, Registry}
  alias Macaw.Template.{Judge, Stacked}

  @enforce_keys [:name, :regions, :order]
  defstruct name: nil, regions: %{}, order: [], layout: :stack, params: %{}, print: nil

  @type t :: %__MODULE__{
          name: String.t(),
          regions: %{String.t() => Region.t()},
          order: [String.t()],
          layout: :stack | {:areas, map()},
          params: %{String.t() => Parameter.t()},
          print: String.t() | nil
        }

  @keys [:name, :regions, :layout, :params, :print]

  @doc false
  defmacro __using__(_opts) do
    quote do
      import Macaw.Template.DSL
    end
  end

  @doc """
  A template from a keyword list or a map with atom keys: `{:ok, template}` or every fault
  at once by path from the template. `name` is `:required` or `{:type, :name}`;
  `regions` that isn't a non-empty list is `{:type, :regions}`, a region's faults are at
  `[:regions, i | path]` and a name given twice is `{:duplicate, name}` at `[:regions, i,
  :name]`; a layout that is neither `:stack` nor `{:areas, options}` is `{:type, :layout}`,
  an areas template's faults as the areas layout gives them; a param's faults are
  `Macaw.Data.Parameter.check/1`'s at `[:params, name | path]`, its `type` defaulting to
  `:category`; a `print` that isn't a name is `{:type, :name}`; another key is
  `:unknown_key`.

      iex> {:ok, t} = Macaw.Template.new(name: :site, regions: [[name: :main, role: :main]])
      iex> {t.name, t.order, t.layout}
      {"site", ["main"], :stack}
  """
  @spec new(map() | keyword()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def new(attrs) do
    case Judge.map(attrs) do
      {:ok, attrs} -> build(attrs)
      :error -> {:error, [{[], {:type, :map}}]}
    end
  end

  defp build(attrs) do
    unknown = for key <- Map.keys(attrs), key not in @keys, do: {[key], :unknown_key}

    {name, n} =
      case Map.fetch(attrs, :name) do
        :error -> {nil, [{[:name], :required}]}
        {:ok, given} -> named(Judge.name(given), [:name])
      end

    {regions, order, r} = regions(Map.get(attrs, :regions))

    {layout, l} =
      case Judge.layout(Map.get(attrs, :layout, :stack)) do
        {:ok, layout} -> {layout, []}
        {:error, faults} -> {:stack, faults}
      end

    {params, p} = params(Map.get(attrs, :params, %{}))

    {print, q} =
      case Map.get(attrs, :print) do
        nil -> {nil, []}
        given -> named(Judge.name(given), [:print])
      end

    case Fault.sort(unknown ++ n ++ r ++ l ++ p ++ q) do
      [] ->
        {:ok,
         %__MODULE__{
           name: name,
           regions: regions,
           order: order,
           layout: layout,
           params: params,
           print: print
         }}

      faults ->
        {:error, faults}
    end
  end

  defp named({:ok, name}, _at), do: {name, []}
  defp named(:error, at), do: {nil, [{at, {:type, :name}}]}

  defp regions([_ | _] = list) do
    {regions, order, faults, _seen} =
      list
      |> Enum.with_index()
      |> Enum.reduce({%{}, [], [], MapSet.new()}, fn {given, i}, {regions, order, faults, seen} ->
        name = given_name(given)

        cond do
          name != nil and MapSet.member?(seen, name) ->
            {regions, order, faults ++ [{[:regions, i, :name], {:duplicate, name}}], seen}

          true ->
            seen = if name, do: MapSet.put(seen, name), else: seen

            case region(given) do
              {:ok, region} ->
                {Map.put(regions, region.name, region), order ++ [region.name], faults, seen}

              {:error, more} ->
                {regions, order, faults ++ for({p, r} <- more, do: {[:regions, i | p], r}), seen}
            end
        end
      end)

    {regions, order, faults}
  end

  defp regions(_other), do: {%{}, [], [{[:regions], {:type, :regions}}]}

  # A region's name as given, spelled, or `nil` for none.
  defp given_name(%Region{name: name}), do: name

  defp given_name(given) do
    with {:ok, map} <- Judge.map(given),
         {:ok, name} <- Map.fetch(map, :name),
         {:ok, spelled} <- Judge.name(name) do
      spelled
    else
      _ -> nil
    end
  end

  defp region(%Region{} = region), do: Region.new(Region.node(region))
  defp region(given), do: Region.new(given)

  defp params(given) do
    case Judge.map(given) do
      {:ok, map} ->
        Enum.reduce(map, {%{}, []}, fn {name, parameter}, {params, faults} ->
          case {Judge.name(name), Judge.map(parameter)} do
            {{:ok, spelled}, {:ok, parameter}} ->
              parameter = Map.put_new(parameter, :type, :category)

              case Macaw.ColorType.check(parameter) do
                :ok ->
                  {Map.put(params, spelled, parameter), faults}

                {:error, more} ->
                  {params, faults ++ for({p, r} <- more, do: {[:params, spelled | p], r})}
              end

            {{:ok, spelled}, :error} ->
              {params, faults ++ [{[:params, spelled], {:type, :parameter}}]}

            {:error, _} ->
              {params, faults ++ [{[:params, Names.name(name)], {:type, :name}}]}
          end
        end)

      :error ->
        {%{}, [{[:params], {:type, :map}}]}
    end
  end

  @doc """
  The template stack `names` stacked (spec/06 §2.4): the template first, then its layers,
  lowest first, each a string or an atom read as its spelling, looked up in the host's
  registry. `{:ok, stacked}`, the template with its layers applied and validated whole, or
  `{:error, faults}`, every fault at once, each naming the layer at fault: its path starts
  with the layer's name (the template's for the template), then the path in the stacked
  template.

  This is the seam with the page: a page stores its stack's names and calls `stack/2`.
  """
  @spec stack([String.t() | atom()], Registry.t()) ::
          {:ok, Stacked.t()} | {:error, [Fault.t(), ...]}
  def stack(names, registry), do: stack(names, registry, [])

  @doc """
  `stack/2` with the page's own last layer and print (spec/06 §2.5, §2.7):

    * `own:`, a map or keyword list of `params:` (values by name) and `regions:` (each
      region's `content:` only), stacked above the registered layers. A key other than
      those is `{[:own, key], :not_allowed}`, a region not declared fillable in the stack
      below `{[:own, :regions, region], :not_fillable}`, a region key other than `content`
      `{[:own, :regions, region, key], :not_allowed}`, an undeclared param
      `{[:own, :params, param], :unknown_param}`. It is the page's last word, so it never
      collides; its faults name it `:own`.
    * `print: true` stacks print last: the template's own `print:` layer, or the automatic
      one hiding every region but `main` and opening disclosures, named `:print`.

  Another option is `{[:opts, key], :unknown_key}`, a `print:` that isn't a boolean
  `{[:opts, :print], {:type, :boolean}}`, and options that aren't a keyword list
  `{[:opts], {:type, :keyword}}`.
  """
  @spec stack([String.t() | atom()], Registry.t(), keyword()) ::
          {:ok, Stacked.t()} | {:error, [Fault.t(), ...]}
  def stack(names, registry, opts), do: Macaw.Template.Stack.stack(names, registry, opts)

  @doc """
  A region's placement (spec/06 §2.6): `{:ok, [kind: kind, kinds: kinds]}`, the kind a
  cell in the region takes when it names none and the kinds it allows, which
  `Macaw.Surface.validate/4` takes as its options; or `{:error, [{[:region],
  {:unknown_region, name}}]}`.
  """
  @spec placement(Stacked.t(), String.t() | atom()) ::
          {:ok, keyword()} | {:error, [Fault.t(), ...]}
  def placement(%Stacked{regions: regions}, name) do
    case Map.fetch(regions, Names.name(name)) do
      {:ok, region} -> {:ok, [kind: Region.kind(region), kinds: Region.kinds(region)]}
      :error -> {:error, [{[:region], {:unknown_region, Names.name(name)}}]}
    end
  end

  @doc """
  A stacked template's provenance: `%{leaves: leaves, masks: masks}`. `leaves` are
  `Macaw.Layers.Fragment.explain/2`'s entries over the masked layers, each leaf's `path`,
  `value`, the `layer` that set it and the layers it `overrode`; `masks` one entry per
  mask path of each layer, `%{layer:, path:, dropped:}`, the layers below whose value at
  the path it dropped, lowest first.
  """
  @spec explain(Stacked.t()) :: %{leaves: [map()], masks: [map()]}
  def explain(%Stacked{} = stacked), do: Macaw.Template.Stack.explain(stacked)
end
