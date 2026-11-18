defmodule Macaw.TemplateTest do
  # Templates, layers and their stack (spec/06 §2.1–§2.4).
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Region, Registry, Template}
  alias Macaw.Template.{Layer, Stacked}

  doctest Macaw.Template
  doctest Macaw.Template.Layer

  @registry Registry.new!([Macaw.Test.TemplatePackage])

  # A registry holding the site template and the given layers, built as values.
  defp with_layers(layers) do
    %{@registry | layers: Map.new(layers, &{&1.name, &1})}
  end

  @tag verifies: "region-keys"
  test "a region builds with a template's keys, round-trips and refuses every bad key" do
    assert {:ok, region} =
             Region.new(
               name: :sidebar,
               role: "navigation",
               label: "Site",
               fillable: true,
               collapse: "drawer",
               breakpoint: :lg,
               content: [{:surface, :site_menu}, %{surface: "news"}, "links"],
               classes: ["site-nav"],
               kinds: ["navigation", :control]
             )

    assert region == %Region{
             name: "sidebar",
             role: :navigation,
             label: "Site",
             fillable: true,
             collapse: :drawer,
             breakpoint: :lg,
             content: ["site_menu", "news", "links"],
             classes: ["site-nav"],
             kinds: [:navigation, :control]
           }

    assert {:ok, plain} = Region.new(name: "main")

    assert {plain.role, plain.label, plain.fillable, plain.hidden, plain.collapse,
            plain.breakpoint, plain.content, plain.classes, plain.kinds} ==
             {:region, nil, false, false, :stack, :md, [], [], nil}

    for r <- [region, plain], do: assert(Region.new(Region.node(r)) == {:ok, r})

    assert Region.new(
             name: "x",
             role: :middle,
             label: "",
             hidden: 1,
             collapse: :fold,
             breakpoint: :xxl,
             content: ["ok", "Not OK", {:surface, 7}],
             classes: ["fine", "mw-grid", "two words"],
             kinds: [:content, :poster],
             shade: :blue
           ) ==
             {:error,
              [
                {[:breakpoint], {:enum, [:sm, :md, :lg, :xl]}},
                {[:classes, 1], {:type, :class}},
                {[:classes, 2], {:type, :class}},
                {[:collapse], {:enum, [:stack, :drawer, :hide, :none]}},
                {[:content, 1], {:type, :surface}},
                {[:content, 2], {:type, :surface}},
                {[:hidden], {:type, :boolean}},
                {[:kinds, 1], {:enum, Macaw.Component.kinds()}},
                {[:label], {:type, :label}},
                {[:role], {:enum, Region.roles()}},
                {[:shade], :unknown_key}
              ]}

    assert Region.new(name: "x", content: :menu, classes: "a", kinds: []) ==
             {:error,
              [
                {[:classes], {:type, :classes}},
                {[:content], {:type, :content}},
                {[:kinds], {:type, :kinds}}
              ]}

    assert Region.classes(region) ==
             "mw-region mw-region-sidebar mw-collapse-drawer mw-below-lg site-nav"

    assert Region.classes(plain) == "mw-region mw-region-main mw-collapse-stack mw-below-md"
    assert Region.kind(region) == :navigation and Region.kind(plain) == :content
    assert Region.kinds(%{region | kinds: nil}) == [:navigation, :control]
    assert Region.kinds(plain) == Macaw.Component.kinds()
    assert Region.kinds(region) == [:navigation, :control]
    assert Region.collapses() == [:stack, :drawer, :hide, :none]
    assert Region.breakpoints() == [:sm, :md, :lg, :xl]
    assert Region.class?("nav_2") and not Region.class?("2nav") and not Region.class?(:nav)
  end

  @tag verifies: "template-new"
  test "a template builds from its regions in order, and every bad key is a fault at once" do
    assert {:ok, template} =
             Template.new(
               name: :site,
               regions: [[name: :header, role: :banner], %Region{name: "main", role: :main}],
               params: [sidebar: [values: [:shown, :hidden], default: :shown]]
             )

    assert template == %Template{
             name: "site",
             regions: %{
               "header" => %Region{name: "header", role: :banner},
               "main" => %Region{name: "main", role: :main}
             },
             order: ["header", "main"],
             layout: :stack,
             params: %{
               "sidebar" => %{type: :category, values: [:shown, :hidden], default: :shown}
             },
             print: nil
           }

    assert {:ok, %Template{layout: {:areas, %{template: [["header"], ["main"]]}}}} =
             Template.new(
               name: "t",
               regions: [[name: :header], [name: :main]],
               layout: {:areas, template: [[:header], [:main]]}
             )

    assert Template.new(
             name: "Site",
             regions: [[name: :main, role: :middle], [name: :main], [name: "a b"]],
             layout: {:areas, template: [["a", "b"], ["a"]]},
             params: %{:sidebar => %{type: :number, default: "wide"}, "Bad Name" => %{}},
             print: 7,
             shade: :red
           ) ==
             {:error,
              [
                {[:layout, :options, :template, 1], {:width, 2, 1}},
                {[:name], {:type, :name}},
                {[:params, "Bad Name"], {:type, :name}},
                {[:params, "sidebar", :default], {:type, :number}},
                {[:print], {:type, :name}},
                {[:regions, 0, :role], {:enum, Region.roles()}},
                {[:regions, 1, :name], {:duplicate, "main"}},
                {[:regions, 2, :name], {:type, :name}},
                {[:shade], :unknown_key}
              ]}

    assert Template.new(regions: [], layout: :grid) ==
             {:error,
              [
                {[:layout], {:type, :layout}},
                {[:name], :required},
                {[:regions], {:type, :regions}}
              ]}

    assert Template.new("site") == {:error, [{[], {:type, :map}}]}

    # Every template operation of the DSL, compiled here so its macros run in the test.
    [{inline, _}] =
      Code.compile_string(~S"""
      defmodule Macaw.TemplateTest.InlineTemplate do
        use Macaw.Template

        template :inline do
          region :top, role: :banner
          region :main, role: :main
          layout {:areas, template: [[:top], [:main]]}
          param :mode, values: [:a, :b], default: :a
          print :inline_print
        end
      end
      """)

    assert Map.new(inline.__template__()) == %{
             name: :inline,
             regions: [[name: :top, role: :banner], [name: :main, role: :main]],
             params: %{mode: %{values: [:a, :b], default: :a}},
             layout: {:areas, template: [[:top], [:main]]},
             print: :inline_print
           }

    assert {:ok, %Template{name: "inline", print: "inline_print"}} =
             Template.new(inline.__template__())

    # The DSL's __template__/0 is the template written out.
    assert {:ok, site} = Template.new(Macaw.Test.Site.__template__())
    assert {:ok, site} == Registry.template(@registry, :site)
    assert site.order == ["header", "sidebar", "main", "footer"]
    assert site.regions["sidebar"].content == ["site_menu"]
    assert site.params["sidebar"].type == :category
  end

  @tag verifies: "layer-new"
  test "a layer holds only what it gives, each DSL operation its keys written out" do
    assert Layer.new(name: :l, on: :site) ==
             {:ok, %Layer{name: "l", on: "site"}}

    assert Layer.new(Macaw.Test.FullWidth.__layer__()) ==
             Layer.new(name: "full_width", on: "site", regions: %{sidebar: %{hidden: true}})

    assert Layer.new(Macaw.Test.ProjectToc.__layer__()) ==
             Layer.new(
               name: "project_toc",
               on: "site",
               mask: [[:regions, "sidebar", :content]],
               regions: %{"sidebar" => %{content: ["table_of_contents"]}}
             )

    assert {:ok, collapsed} = Layer.new(Macaw.Test.Collapsed.__layer__())
    assert collapsed.params == %{"sidebar" => :collapsed}
    assert collapsed.regions == %{"sidebar" => %{collapse: :none}}

    # Every layer operation of the DSL, compiled here so its macros run in the test.
    [{inline, _}] =
      Code.compile_string(~S"""
      defmodule Macaw.TemplateTest.InlineLayer do
        use Macaw.Template

        layer :inline, on: :site do
          hide :header
          show :footer
          fill :main, [surface: :a, surface: :b]
          region :sidebar, collapse: :none
          set :sidebar, :hidden
          order [:header, :sidebar, :main, :footer]
          layout :stack
          open_disclosures()
          mask [:params, :sidebar]
          mask [:order]
        end
      end
      """)

    assert {:ok, layer} = Layer.new(inline.__layer__())

    assert layer == %Layer{
             name: "inline",
             on: "site",
             regions: %{
               "header" => %{hidden: true},
               "footer" => %{hidden: false},
               "main" => %{content: ["a", "b"]},
               "sidebar" => %{collapse: :none}
             },
             params: %{"sidebar" => :hidden},
             order: ["header", "sidebar", "main", "footer"],
             layout: :stack,
             disclosures: :open,
             mask: [[:params, "sidebar"], [:order]]
           }

    [{masked, _}] =
      Code.compile_string(~S"""
      defmodule Macaw.TemplateTest.InlineMaskAll do
        use Macaw.Template
        layer :all, on: :site, do: mask(:all)
      end
      """)

    assert {:ok, %Layer{mask: :all}} = Layer.new(masked.__layer__())

    assert {:ok, aside} = Layer.new(Macaw.Test.Aside.__layer__())
    assert aside.order == ["header", "sidebar", "main", "aside", "footer"]

    assert Layer.new(name: :l, on: :t, mask: :all, disclosures: "open", layout: :stack) ==
             {:ok, %Layer{name: "l", on: "t", mask: :all, disclosures: :open, layout: :stack}}

    assert Layer.new(
             on: "Site",
             regions: %{:main => %{role: :middle, name: "x"}, "Bad" => %{}, :side => :wide},
             order: [:a, "B"],
             layout: :grid,
             params: %{"Bad" => 1},
             disclosures: :shut,
             mask: [[:regions, :main, :name], [:order], [:cells]],
             shade: :red
           ) ==
             {:error,
              [
                {[:disclosures], {:enum, [:default, :open]}},
                {[:layout], {:type, :layout}},
                {[:mask, 0], {:type, :mask}},
                {[:mask, 2], {:type, :mask}},
                {[:name], :required},
                {[:on], {:type, :name}},
                {[:order], {:type, :order}},
                {[:params, "Bad"], {:type, :name}},
                {[:regions, "Bad"], {:type, :name}},
                {[:regions, "main", :name], :unknown_key},
                {[:regions, "main", :role], {:enum, Region.roles()}},
                {[:regions, "side"], {:type, :map}},
                {[:shade], :unknown_key}
              ]}

    assert Layer.new(name: :l, on: :t, mask: :some) == {:error, [{[:mask], {:type, :mask}}]}
    assert Layer.new(7) == {:error, [{[], {:type, :map}}]}
  end

  # A layer of generated changes to the site's regions and its param, masking what it
  # sets, so no two layers collide.
  defp layer_gen(i) do
    region =
      fixed_map(%{
        collapse: member_of(Region.collapses()),
        breakpoint: member_of(Region.breakpoints()),
        hidden: boolean(),
        content: list_of(member_of(["a", "b", "c"]), max_length: 3)
      })

    gen all(
          # Each region's changes, or none: a fixed map over the four names, since a map
          # of drawn names repeats them past StreamData's duplicate limit (seed 694411).
          regions <-
            fixed_map(Map.new(["header", "sidebar", "main", "footer"], &{&1, optional(region)})),
          param <- one_of([constant(nil), member_of([:shown, :collapsed, :hidden])])
        ) do
      # main stays shown: a hidden main fails the whole stack (§2.6), not a merge rule.
      regions =
        regions
        |> Map.update("main", %{}, &Map.delete(&1, :hidden))
        |> Map.reject(fn {_name, keys} -> keys == %{} end)

      params = if param, do: %{"sidebar" => param}, else: %{}

      mask =
        for({name, keys} <- regions, key <- Map.keys(keys), do: [:regions, name, key]) ++
          for name <- Map.keys(params), do: [:params, name]

      {:ok, layer} =
        Layer.new(name: "gen_#{i}", on: :site, regions: regions, params: params, mask: mask)

      layer
    end
  end

  defp optional(gen) do
    gen(
      all(
        map <- gen,
        keep <- list_of(member_of(Map.keys(map)), max_length: 4),
        do: Map.take(map, keep)
      )
    )
  end

  @tag verifies: "stack-merge-rules"
  property "stacking follows each merge rule, and explain names who set each value" do
    {:ok, site} = Registry.template(@registry, :site)

    check all(
            n <- integer(1..3),
            layers <- fixed_list(for i <- 1..n, do: layer_gen(i))
          ) do
      registry = with_layers(layers)
      names = ["site" | Enum.map(layers, & &1.name)]
      assert {:ok, %Stacked{} = stacked} = Template.stack(names, registry)

      # Regions deep by name: each key is the highest layer's that set it, else the
      # template's; content overridden whole; one region's collapse alone.
      for {name, region} <- site.regions, key <- [:collapse, :breakpoint, :hidden, :content] do
        setters = for l <- layers, Map.has_key?(Map.get(l.regions, name, %{}), key), do: l

        expected =
          if setters == [],
            do: Map.fetch!(region, key),
            else: List.last(setters).regions[name][key]

        assert Map.fetch!(stacked.regions[name], key) == expected
        others = Map.drop(Map.from_struct(region), [:collapse, :breakpoint, :hidden, :content])
        assert Map.take(Map.from_struct(stacked.regions[name]), Map.keys(others)) == others
      end

      # Params overridden by name.
      setters = for l <- layers, Map.has_key?(l.params, "sidebar"), do: l.params["sidebar"]
      assert stacked.params == %{"sidebar" => List.last([:shown | setters])}

      # Each stacked region is Region.new/1's.
      for {_name, region} <- stacked.regions,
          do: assert(Region.new(Region.node(region)) == {:ok, region})

      # Explain's leaves are the stacked values, each with the highest layer that set it.
      %{leaves: leaves} = Template.explain(stacked)

      for %{path: [:regions, name, key], value: value, layer: layer} <- leaves do
        assert Map.fetch!(stacked.regions[name], key) == value
        setters = for l <- layers, Map.has_key?(Map.get(l.regions, name, %{}), key), do: l.name
        assert layer == List.last(["site" | setters])
      end

      assert stacked.warnings == []
    end
  end

  @tag verifies: "stack-masks"
  test "a mask drops a lower value, raises no collision, and explain names it" do
    # project_toc masks the sidebar's content, so project_news's fill below it is dropped.
    assert {:ok, stacked} = Template.stack(["site", "project_news", "project_toc"], @registry)
    assert stacked.regions["sidebar"].content == ["table_of_contents"]
    assert stacked.warnings == []

    assert %{leaves: leaves, masks: masks} = Template.explain(stacked)

    assert masks == [
             %{
               layer: "project_toc",
               path: [:regions, "sidebar", :content],
               dropped: ["site", "project_news"]
             }
           ]

    assert %{layer: "project_toc", overrode: [], value: ["table_of_contents"]} =
             Enum.find(leaves, &(&1.path == [:regions, "sidebar", :content]))

    # A mask with nothing set over it lets nothing through: the region's content is gone.
    {:ok, bare} = Layer.new(name: :bare, on: :site, mask: [[:regions, :sidebar, :content]])
    assert {:ok, stacked} = Template.stack(["site", "bare"], with_layers([bare]))
    assert stacked.regions["sidebar"].content == []

    assert Template.explain(stacked).masks == [
             %{layer: "bare", path: [:regions, "sidebar", :content], dropped: ["site"]}
           ]

    # A mask of a whole region drops it, and the order then names a region no one has.
    {:ok, drop} = Layer.new(name: :drop, on: :site, mask: [[:regions, :footer]])

    assert Template.stack(["site", "drop"], with_layers([drop])) ==
             {:error, [{["drop", :order, 3], {:unknown_region, "footer"}}]}

    {:ok, all} =
      Layer.new(
        name: :all,
        on: :site,
        mask: :all,
        order: ["main"],
        regions: %{main: %{role: :main}}
      )

    assert {:ok, stacked} = Template.stack(["site", "all"], with_layers([all]))
    assert Map.keys(stacked.regions) == ["main"] and stacked.params == %{"sidebar" => :shown}
    assert [%{layer: "all", path: :all, dropped: ["site"]}] = Template.explain(stacked).masks
  end

  @tag verifies: "stack-collisions"
  test "an unmasked conflicting collision is a fault, an undo a warning, overriding the template neither" do
    assert Template.stack(["site", "project_toc", "project_news"], @registry) ==
             {:error,
              [{["project_news", :regions, "sidebar", :content], {:collision, "project_toc"}}]}

    # Overriding the template is what a layer is for.
    assert {:ok, %Stacked{warnings: []} = news} =
             Template.stack(["site", "project_news"], @registry)

    assert news.regions["sidebar"].content == ["news"]

    # Setting the template's value back over a lower layer's is an undo, a warning.
    assert {:ok, stacked} = Template.stack(["site", "full_width", "show_sidebar"], @registry)

    assert stacked.warnings == [
             {["show_sidebar", :regions, "sidebar", :hidden], {:undoes, "full_width"}}
           ]

    refute stacked.regions["sidebar"].hidden

    # Two layers agreeing on a value don't collide.
    {:ok, also} = Layer.new(name: :also, on: :site, regions: %{sidebar: %{content: ["news"]}})
    news_layer = elem(Registry.layer(@registry, :project_news), 1)

    assert {:ok, %Stacked{warnings: []}} =
             Template.stack(["site", "project_news", "also"], with_layers([news_layer, also]))

    # Params collide as region keys do.
    {:ok, hidden} = Layer.new(name: :hidden, on: :site, params: %{sidebar: :hidden})
    collapsed = elem(Registry.layer(@registry, :collapsed), 1)

    assert Template.stack(["site", "collapsed", "hidden"], with_layers([collapsed, hidden])) ==
             {:error, [{["hidden", :params, "sidebar"], {:collision, "collapsed"}}]}
  end

  @tag verifies: "stack-names"
  test "the names are checked first, and a result that fails names the layer at fault" do
    assert Template.stack([:site, :full_width], @registry) |> elem(0) == :ok

    assert Template.stack(["nope", "nada", "full_width", "full_width"], @registry) ==
             {:error,
              [
                {[:names, 0], {:unknown_template, "nope"}},
                {[:names, 1], {:unknown_layer, "nada"}},
                {[:names, 3], {:duplicate, "full_width"}}
              ]}

    blog = Registry.new!([Macaw.Test.TemplatePackage, Macaw.Test.BlogPackage])

    assert Template.stack(["blog", "full_width"], blog) ==
             {:error, [{[:names, 1], {:not_on, "site"}}]}

    assert Template.stack([], @registry) == {:error, [{[:names], {:type, :names}}]}
    assert Template.stack("site", @registry) == {:error, [{[:names], {:type, :names}}]}
    assert Template.stack(["site"], %{}) == {:error, [{[:registry], {:type, :registry}}]}

    # A bad param, a region value and an order missing an added region name their layer.
    assert Template.stack(["site", "forgetful", "bad_value"], @registry) ==
             {:error,
              [
                {["bad_value", :params, "sidebar"], {:enum, [:shown, :collapsed, :hidden]}},
                {["forgetful", :order], {:missing, "aside"}}
              ]}

    assert {:ok, aside} = Template.stack(["site", "aside"], @registry)
    assert aside.order == ["header", "sidebar", "main", "aside", "footer"]

    assert aside.regions["aside"] == %Region{
             name: "aside",
             role: :complementary,
             content: ["related"]
           }

    {:ok, unknown} = Layer.new(name: :unknown, on: :site, params: %{width: 3})

    assert Template.stack(["site", "unknown"], with_layers([unknown])) ==
             {:error, [{["unknown", :params, "width"], :unknown_param}]}
  end

  @tag verifies: "registry-templates"
  test "a registry holds its packages' templates and layers, closed to the rest, faults at once" do
    assert {:ok, site} = Registry.template(@registry, "site")
    assert Registry.template(@registry, :site) == {:ok, site}
    assert {:ok, %Layer{on: "site"}} = Registry.layer(@registry, :full_width)

    assert Registry.layer(@registry, "site") == :error and
             Registry.template(@registry, 7) == :error

    assert Enum.map(Registry.templates(@registry), &elem(&1, 0)) == ["site"]
    assert "aside" == hd(Enum.map(Registry.layers(@registry), &elem(&1, 0)))

    assert Registry.templates(Registry.new!([])) == [] and
             Registry.layers(Registry.new!([])) == []

    # Loaded, but its package isn't listed.
    assert Registry.template(Registry.new!([Macaw.Test.Package]), :site) == :error

    assert Registry.new([Macaw.Test.TemplatePackage, Macaw.Test.BrokenPackage]) ==
             {:error,
              [
                {[],
                 {:duplicate_template, "site",
                  [
                    {Macaw.Test.Site, Macaw.Test.TemplatePackage},
                    {Macaw.Test.SiteAgain, Macaw.Test.BrokenPackage}
                  ]}},
                {[Macaw.Test.BrokenPackage, Macaw.Test.Broken, :regions, 0, :role],
                 {:enum, Region.roles()}},
                {[Macaw.Test.BrokenPackage, Macaw.Test.Orphan, :on],
                 {:unknown_template, "nowhere"}}
              ]}

    assert Registry.new([Macaw.Test.BlogAlonePackage]) ==
             {:error,
              [
                {[Macaw.Test.BlogAlonePackage, Macaw.Test.Blog, :print],
                 {:unknown_layer, "blog_print"}}
              ]}

    assert {:ok, _} = Registry.new([Macaw.Test.BlogPackage])
  end
end
