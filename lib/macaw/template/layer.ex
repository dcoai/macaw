defmodule Macaw.Template.Layer do
  @moduledoc """
  A layer on a template (spec/06 §2.3): `%Macaw.Template.Layer{name, on, regions, order,
  layout, params, disclosures, mask}`, a fragment of a template holding only what it gives.

    * `name`, its name, and `on`, the template it stacks on, both required;
    * `regions`, what it changes of each region by name, a region's keys but its name; a
      region the template lacks is added;
    * `order`, the regions' order restated, and `layout`, the layout restated, or `nil`;
    * `params`, values of the template's params by name;
    * `disclosures`, `:open` or `:default`, or `nil`;
    * `mask`, the paths it drops from below before it stacks, or `:all`.

  A layer is written in code with `use Macaw.Template` and `layer/2`, or built from its
  keys by `new/1`. `Macaw.Template.stack/2` stacks it.

      iex> {:ok, layer} = Macaw.Template.Layer.new(name: :full_width, on: :site, regions: [sidebar: [hidden: true]])
      iex> {layer.on, layer.regions}
      {"site", %{"sidebar" => %{hidden: true}}}
  """

  alias Macaw.Layers.{Fault, Names}
  alias Macaw.Template.Judge

  @enforce_keys [:name, :on]
  defstruct name: nil,
            on: nil,
            regions: %{},
            order: nil,
            layout: nil,
            params: %{},
            disclosures: nil,
            mask: []

  @type path :: [atom() | String.t(), ...]

  @type t :: %__MODULE__{
          name: String.t(),
          on: String.t(),
          regions: %{String.t() => map()},
          order: [String.t()] | nil,
          layout: :stack | {:areas, map()} | nil,
          params: %{String.t() => term()},
          disclosures: :default | :open | nil,
          mask: [path()] | :all
        }

  @keys [:name, :on, :regions, :order, :layout, :params, :disclosures, :mask]

  @doc """
  A layer from a keyword list or a map with atom keys: `{:ok, layer}` or every fault at
  once by path. `name` and `on` are `:required` or `{:type, :name}`; a region's key is
  judged as `Macaw.Region.new/1` judges it, at `[:regions, region, key]`, its `name`
  `:unknown_key`, and a region name that isn't one `{:type, :name}` at `[:regions,
  region]`; an `order` that isn't a list of names `{:type, :order}`; a layout as a
  template's; a param name that isn't one `{:type, :name}`; `disclosures`
  `{:enum, [:default, :open]}`; a mask's path that isn't one of a template's
  `{:type, :mask}` at `[:mask, i]`; another key `:unknown_key`.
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
    {name, n} = required_name(attrs, :name)
    {on, o} = required_name(attrs, :on)
    {regions, r} = regions(Map.get(attrs, :regions, %{}))
    {order, d} = order(Map.get(attrs, :order))
    {layout, l} = layout(Map.get(attrs, :layout))
    {params, p} = params(Map.get(attrs, :params, %{}))
    {disclosures, c} = disclosures(Map.get(attrs, :disclosures))
    {mask, m} = mask(Map.get(attrs, :mask, []))

    case Fault.sort(unknown ++ n ++ o ++ r ++ d ++ l ++ p ++ c ++ m) do
      [] ->
        {:ok,
         %__MODULE__{
           name: name,
           on: on,
           regions: regions,
           order: order,
           layout: layout,
           params: params,
           disclosures: disclosures,
           mask: mask
         }}

      faults ->
        {:error, faults}
    end
  end

  defp required_name(attrs, key) do
    case Map.fetch(attrs, key) do
      :error ->
        {nil, [{[key], :required}]}

      {:ok, given} ->
        case Judge.name(given) do
          {:ok, name} -> {name, []}
          :error -> {nil, [{[key], {:type, :name}}]}
        end
    end
  end

  defp regions(given) do
    case Judge.map(given) do
      {:ok, map} ->
        Enum.reduce(map, {%{}, []}, fn {name, keys}, {regions, faults} ->
          at = [:regions, Names.name(name)]

          case {Judge.name(name), Judge.map(keys)} do
            {{:ok, spelled}, {:ok, keys}} ->
              {changes, more} = Judge.changes(keys)

              {Map.put(regions, spelled, changes),
               faults ++ for({p, r} <- more, do: {at ++ p, r})}

            {{:ok, _spelled}, :error} ->
              {regions, faults ++ [{at, {:type, :map}}]}

            {:error, _keys} ->
              {regions, faults ++ [{at, {:type, :name}}]}
          end
        end)

      :error ->
        {%{}, [{[:regions], {:type, :map}}]}
    end
  end

  defp order(nil), do: {nil, []}

  defp order(list) when is_list(list) do
    names = Enum.map(list, &Judge.name/1)

    if Enum.all?(names, &match?({:ok, _}, &1)),
      do: {Enum.map(names, &elem(&1, 1)), []},
      else: {nil, [{[:order], {:type, :order}}]}
  end

  defp order(_other), do: {nil, [{[:order], {:type, :order}}]}

  defp layout(nil), do: {nil, []}

  defp layout(given) do
    case Judge.layout(given) do
      {:ok, layout} -> {layout, []}
      {:error, faults} -> {nil, faults}
    end
  end

  defp params(given) do
    case Judge.map(given) do
      {:ok, map} ->
        Enum.reduce(map, {%{}, []}, fn {name, value}, {params, faults} ->
          case Judge.name(name) do
            {:ok, spelled} -> {Map.put(params, spelled, value), faults}
            :error -> {params, faults ++ [{[:params, Names.name(name)], {:type, :name}}]}
          end
        end)

      :error ->
        {%{}, [{[:params], {:type, :map}}]}
    end
  end

  defp disclosures(nil), do: {nil, []}

  defp disclosures(given) do
    case Judge.enum(given, [:default, :open]) do
      {:ok, value} -> {value, []}
      {:error, _} -> {nil, [{[:disclosures], {:enum, [:default, :open]}}]}
    end
  end

  defp mask(:all), do: {:all, []}

  defp mask(paths) when is_list(paths) do
    paths
    |> Enum.with_index()
    |> Enum.reduce({[], []}, fn {path, i}, {mask, faults} ->
      case mask_path(path) do
        {:ok, path} -> {mask ++ [path], faults}
        :error -> {mask, faults ++ [{[:mask, i], {:type, :mask}}]}
      end
    end)
  end

  defp mask(_other), do: {[], [{[:mask], {:type, :mask}}]}

  @doc """
  Whether a term is a mask's path, read with its names spelled: `{:ok, path}` or `:error`.
  The paths are `[:regions]`, `[:regions, region]`, `[:regions, region, key]`,
  `[:params]`, `[:params, param]`, `[:order]`, `[:layout]` and `[:disclosures]`.

      iex> Macaw.Template.Layer.mask_path([:regions, :sidebar, :content])
      {:ok, [:regions, "sidebar", :content]}
      iex> Macaw.Template.Layer.mask_path([:regions, :sidebar, :name])
      :error
  """
  @spec mask_path(term()) :: {:ok, path()} | :error
  def mask_path([key]) when key in [:regions, :params, :order, :layout, :disclosures],
    do: {:ok, [key]}

  def mask_path([key, name]) when key in [:regions, :params] do
    case Judge.name(name) do
      {:ok, spelled} -> {:ok, [key, spelled]}
      :error -> :error
    end
  end

  def mask_path([:regions, name, key]) do
    with true <- key in Judge.region_keys(), {:ok, spelled} <- Judge.name(name) do
      {:ok, [:regions, spelled, key]}
    else
      _ -> :error
    end
  end

  def mask_path(_other), do: :error
end
