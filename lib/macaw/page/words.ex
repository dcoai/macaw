defmodule Macaw.Page.Words do
  @moduledoc false
  # The page document's closed vocabularies (spec/06 §1.1): the keys its JSON form reads as
  # atoms, and the atoms a `$atom` may spell. Region, surface and param names are strings
  # in name maps (`Macaw.Page.name_map?/1`), never keys.

  alias Macaw.Layers.Vocabulary

  @keys [
    :page,
    :name,
    :path,
    :title,
    :h1,
    :template,
    :regions,
    :surface,
    :params,
    :type,
    :default,
    :values,
    :values_from,
    :doc
  ]

  # A param's type is the document's own word.
  @atoms [:time, :number, :category, :text, :color, :point]

  @key_table Vocabulary.table(@keys)
  @atom_table Vocabulary.table(@atoms)

  @doc false
  @spec keys() :: Vocabulary.table()
  def keys, do: @key_table

  @doc false
  @spec atoms() :: Vocabulary.table()
  def atoms, do: @atom_table
end

defmodule Macaw.Page.Tags do
  @moduledoc false
  # The page document's tag table: a point, and the colors', for a param's default and
  # values.
  use Macaw.Layers.Tags, live: ["$point" | Macaw.Layers.Color.Form.tags()]
end
