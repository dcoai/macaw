defmodule Macaw.Test.Board do
  @moduledoc false
  # A template with a persistent region that holds content, for the page DAG's crossing
  # edges (spec/03 §6.4).
  use Macaw.Template

  template :board do
    region(:main, role: :main, fillable: true)
    region(:sidebar, role: :complementary, persistent: true, fillable: true)
  end
end

defmodule Macaw.Test.Flat do
  @moduledoc false
  # The board's regions, none persistent.
  use Macaw.Template

  template :flat do
    region(:main, role: :main, fillable: true)
    region(:sidebar, role: :complementary, fillable: true)
  end
end

defmodule Macaw.Test.BoardPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Board, Macaw.Test.Flat]
end
