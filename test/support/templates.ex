defmodule Macaw.Test.Site do
  @moduledoc false
  use Macaw.Template

  template :site do
    region(:header, role: :banner)

    region(:sidebar,
      role: :navigation,
      label: "Site",
      persistent: true,
      fillable: true,
      collapse: :drawer,
      content: [surface: :site_menu]
    )

    region(:main, role: :main, fillable: true)
    region(:footer, role: :contentinfo)
    param(:sidebar, values: [:shown, :collapsed, :hidden], default: :shown)
  end
end

defmodule Macaw.Test.FullWidth do
  @moduledoc false
  use Macaw.Template
  layer(:full_width, on: :site, do: hide(:sidebar))
end

defmodule Macaw.Test.ProjectToc do
  @moduledoc false
  use Macaw.Template

  layer :project_toc, on: :site do
    mask([:regions, :sidebar, :content])
    fill(:sidebar, surface: :table_of_contents)
  end
end

defmodule Macaw.Test.ProjectNews do
  @moduledoc false
  use Macaw.Template
  layer(:project_news, on: :site, do: fill(:sidebar, surface: :news))
end

defmodule Macaw.Test.ShowSidebar do
  @moduledoc false
  use Macaw.Template
  layer(:show_sidebar, on: :site, do: show(:sidebar))
end

defmodule Macaw.Test.Collapsed do
  @moduledoc false
  use Macaw.Template

  layer :collapsed, on: :site do
    set(:sidebar, :collapsed)
    region(:sidebar, collapse: :none)
  end
end

defmodule Macaw.Test.Aside do
  @moduledoc false
  use Macaw.Template

  layer :aside, on: :site do
    region(:aside, role: :complementary, content: [surface: :related])
    order([:header, :sidebar, :main, :aside, :footer])
  end
end

defmodule Macaw.Test.Forgetful do
  @moduledoc false
  use Macaw.Template
  layer(:forgetful, on: :site, do: region(:aside, role: :complementary))
end

defmodule Macaw.Test.BadValue do
  @moduledoc false
  use Macaw.Template
  layer(:bad_value, on: :site, do: set(:sidebar, :sideways))
end

defmodule Macaw.Test.TemplatePackage do
  @moduledoc false
  def __members__,
    do: [
      Macaw.Test.Site,
      Macaw.Test.FullWidth,
      Macaw.Test.ProjectToc,
      Macaw.Test.ProjectNews,
      Macaw.Test.ShowSidebar,
      Macaw.Test.Collapsed,
      Macaw.Test.Aside,
      Macaw.Test.Forgetful,
      Macaw.Test.BadValue,
      Macaw.Test.Note
    ]
end

defmodule Macaw.Test.Blog do
  @moduledoc false
  use Macaw.Template

  template :blog do
    region(:main, role: :main)
    print(:blog_print)
  end
end

defmodule Macaw.Test.BlogPrint do
  @moduledoc false
  use Macaw.Template
  layer(:blog_print, on: :blog, do: region(:main, classes: ["print"]))
end

defmodule Macaw.Test.BlogPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Blog, Macaw.Test.BlogPrint]
end

defmodule Macaw.Test.Broken do
  @moduledoc false
  use Macaw.Template

  template :broken do
    region(:main, role: :middle)
    print(:nowhere)
  end
end

defmodule Macaw.Test.Orphan do
  @moduledoc false
  use Macaw.Template
  layer(:orphan, on: :nowhere, do: hide(:main))
end

defmodule Macaw.Test.SiteAgain do
  @moduledoc false
  use Macaw.Template
  template(:site, do: region(:main, role: :main))
end

defmodule Macaw.Test.BrokenPackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Broken, Macaw.Test.Orphan, Macaw.Test.SiteAgain]
end

defmodule Macaw.Test.BlogAlonePackage do
  @moduledoc false
  def __members__, do: [Macaw.Test.Blog]
end

defmodule Macaw.Test.NoFixedRegions do
  @moduledoc false
  # A kit check set: every region collapses on a narrow screen.
  @behaviour Macaw.Template.Kit.Set

  @impl true
  def check(stacked) do
    for {name, %{collapse: :none}} <- stacked.regions,
        do: {[List.last([stacked.template | stacked.layers]), :regions, name, :collapse], :fixed}
  end
end
