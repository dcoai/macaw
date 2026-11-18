defmodule Macaw.Test.DenseTable do
  @moduledoc false
  # A preset of the built-in table's settings (spec/07 §1).
  def __preset__,
    do: [
      name: "dense_table",
      component: "macaw.table",
      settings: %{"caption" => "Services", "order" => "desc"},
      doc: "the services table, newest first"
    ]
end

defmodule Macaw.Test.StatPreset do
  @moduledoc false
  # A preset of another component's settings.
  def __preset__, do: %{name: "big_stat", component: "macaw.stat", settings: %{}}
end

defmodule Macaw.Test.PresetPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.DenseTable, Macaw.Test.StatPreset]
end

defmodule Macaw.Test.DenseTableAgain do
  @moduledoc false
  def __preset__, do: [name: "dense_table", component: "macaw.table"]
end

defmodule Macaw.Test.NowherePreset do
  @moduledoc false
  def __preset__, do: [name: "nowhere", component: "test.nowhere"]
end

defmodule Macaw.Test.BrokenPreset do
  @moduledoc false
  def __preset__, do: [name: "Broken!", settings: []]
end

defmodule Macaw.Test.BadPresetPackage do
  @moduledoc false
  def __members__,
    do: [
      Macaw.Test.DenseTable,
      Macaw.Test.DenseTableAgain,
      Macaw.Test.NowherePreset,
      Macaw.Test.BrokenPreset
    ]
end
