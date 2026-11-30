defmodule Macaw.Surface.Words do
  @moduledoc false
  # The surface document's closed vocabularies (spec/06 §3.1): the keys its JSON form reads
  # as atoms, and the atoms a `$atom` may spell. Names (cells, slots, roles, settings and
  # params) are strings in name maps (`Macaw.Surface.name_map?/1`), never keys, so a name
  # never collides with the document's own keys.

  alias Macaw.Layers.Vocabulary

  @keys [
    :surface,
    :name,
    :title,
    :layout,
    :cells,
    :component,
    :kind,
    :settings,
    :preset,
    :slots,
    :source,
    :fields,
    :params,
    :place,
    :x,
    :y,
    :w,
    :h,
    :columns,
    :order,
    :template,
    :area,
    :state,
    :variables,
    :default,
    :doc,
    :links,
    :type,
    :values,
    :values_from,
    :multi,
    :max,
    :initial,
    :scope,
    :persist,
    :snapshot,
    :actions,
    :on,
    :set,
    :value,
    :navigate,
    :reset,
    :add,
    :remove,
    :exports,
    :from,
    :panes,
    :label,
    :colors
  ]

  # A state source's type and scope are the document's own words (spec/03 §1.1).
  @atoms [:grid, :navigation, :content, :control, :container] ++
           [:time, :number, :category, :text, :color, :point] ++
           [:local, :surface, :page, :region, :session, :viewer, :shared] ++
           [:view, :all]

  @key_table Vocabulary.table(@keys)
  @atom_table Vocabulary.table(@atoms)

  @doc false
  @spec keys() :: Vocabulary.table()
  def keys, do: @key_table

  @doc false
  @spec atoms() :: Vocabulary.table()
  def atoms, do: @atom_table
end

defmodule Macaw.Surface.Tags do
  @moduledoc false
  # The surface document's tag table (spec/01 §6 of macaw_layers): a point, a layout with
  # options, the state's (a binding, a host's or a page param's initial value, an event
  # path), and the
  # colors'.
  use Macaw.Layers.Tags,
    live: [
      "$point",
      "$layout",
      "$state",
      "$host",
      "$param",
      "$export",
      "$event" | Macaw.Layers.Color.Form.tags()
    ]
end
