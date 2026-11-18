defmodule Macaw.Template.Stacked do
  @moduledoc """
  A template stack, stacked and validated whole (spec/06 §2.4): what
  `Macaw.Template.stack/2` answers.

    * `template`, the template's name, and `layers`, the layers' names in stacking order;
    * `regions`, the regions by name, each a `%Macaw.Region{}`, and `order`, their DOM
      order;
    * `layout`, `:stack` or `{:areas, options}`;
    * `params`, the template's params' values, defaults filled;
    * `disclosures`, `:default` or `:open`;
    * `own` and `print`, whether the page's own layer and print are stacked;
    * `warnings`, each `{path, {:undoes, layer}}`, a layer setting the template's value
      back over a lower layer's, at the higher layer's path.

  `Macaw.Template.explain/1` reads its provenance.
  """

  @enforce_keys [:template, :layers, :regions, :order, :layout, :params]
  defstruct template: nil,
            layers: [],
            regions: %{},
            order: [],
            layout: :stack,
            params: %{},
            disclosures: :default,
            own: false,
            print: false,
            warnings: [],
            fragments: [],
            masks: []

  @type t :: %__MODULE__{
          template: String.t(),
          layers: [String.t() | :own | :print],
          regions: %{String.t() => Macaw.Region.t()},
          order: [String.t()],
          layout: :stack | {:areas, map()},
          params: %{String.t() => term()},
          disclosures: :default | :open,
          own: boolean(),
          print: boolean(),
          warnings: [Macaw.Layers.Fault.t()],
          fragments: [{String.t() | atom(), map()}],
          masks: [map()]
        }
end
