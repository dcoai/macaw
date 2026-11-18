defmodule Macaw.Template.Fragment do
  @moduledoc false
  # A template as macaw_layers' fragment type (spec/06 §2.4): the merge rules a stack runs
  # under, so a template's stack is the fragment kernel's cascade and never a second one.
  #
  #   regions      :deep by name, each a :region node
  #   a region's keys, content and collapse among them: :override, key by key in its node
  #   params       :override, by name in its :params node
  #   order, layout, disclosures: :override

  @behaviour Macaw.Layers.Fragment

  alias Macaw.Template.Layer

  @impl true
  def root, do: :template

  @impl true
  def key(:template, :regions), do: %{merge: :deep, node: :region, element: :region}
  def key(:template, :params), do: %{merge: :override, node: :params}
  def key(:template, key) when key in [:order, :layout, :disclosures], do: %{merge: :override}
  def key(_kind, _key), do: nil

  @impl true
  def kinds, do: [:template]

  @impl true
  def wrapper(_key), do: nil

  @impl true
  def place(_kind, body, _key), do: {:ok, body}

  # The template as the stack's lowest layer: every key it has, each region whole.
  def base(%Macaw.Template{} = template) do
    %{
      regions:
        Map.new(template.regions, fn {name, region} ->
          {name, region |> Map.from_struct() |> Map.delete(:name)}
        end),
      order: template.order,
      layout: template.layout,
      params: for({name, %{default: default}} <- template.params, into: %{}, do: {name, default}),
      disclosures: :default
    }
  end

  # A layer as a fragment: only what it gives.
  def layer(%Layer{} = layer) do
    [
      regions: if(layer.regions == %{}, do: nil, else: layer.regions),
      order: layer.order,
      layout: layer.layout,
      params: if(layer.params == %{}, do: nil, else: layer.params),
      disclosures: layer.disclosures
    ]
    |> Enum.reject(&is_nil(elem(&1, 1)))
    |> Map.new()
  end
end
