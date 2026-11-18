defmodule Macaw.Test.Pair do
  @moduledoc false
  # A container of exactly two panes, both shown: two disclosures, for the pane count.
  use Macaw.Component, name: "test.pair", kinds: [:container]
  @behaviour Macaw.Container

  @impl Macaw.Container
  def panes, do: {2, 2}

  @impl Macaw.Component
  def render(:container, assigns) do
    panes = Macaw.Builtin.Panes.panes(assigns.settings)

    {:safe,
     for pane <- panes do
       id = Macaw.Component.Context.id(assigns.context, "p-" <> pane.name)

       [
         ~s(<button type="button" aria-expanded="true" aria-controls="#{id}">),
         Macaw.Builtin.Panes.escape(pane.label || "Pane"),
         ~s(</button><div id="#{id}">),
         Macaw.Builtin.Panes.html(pane),
         "</div>"
       ]
     end}
  end
end

defmodule Macaw.Test.Panels do
  @moduledoc false
  # A template whose main allows content and containers only.
  use Macaw.Template

  template :panels do
    region(:main, role: :main, fillable: true, kinds: [:content, :container])
  end
end

defmodule Macaw.Test.ContainerPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Pair, Macaw.Test.Panels]
end
