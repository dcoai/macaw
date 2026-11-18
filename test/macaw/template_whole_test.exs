defmodule Macaw.TemplateWholeTest do
  # The stack validated whole, the page's own layer, print and kind placement
  # (spec/06 §2.5–§2.7).
  use ExUnit.Case, async: true

  alias Macaw.{Region, Registry, Surface, Template}
  alias Macaw.Template.{Layer, Stacked}

  @registry Registry.new!([Macaw.Test.TemplatePackage, Macaw.Test.HookedPackage])

  defp layer(keys) do
    {:ok, layer} = Layer.new(Keyword.put_new(keys, :on, :site))
    layer
  end

  defp with_layers(registry \\ @registry, layers),
    do: %{registry | layers: Map.merge(registry.layers, Map.new(layers, &{&1.name, &1}))}

  defp with_template(attrs, layers \\ []) do
    {:ok, template} = Template.new(attrs)
    registry = %{@registry | templates: Map.put(@registry.templates, template.name, template)}
    with_layers(registry, layers)
  end

  @tag verifies: "stack-whole"
  test "the stacked result is validated whole, each fault naming the layer at fault" do
    # Two mains: the second in DOM order is at fault, named by the layer that set its role.
    two = layer(name: :two_mains, regions: %{footer: %{role: :main}})

    assert Template.stack(["site", "two_mains"], with_layers([two])) ==
             {:error,
              [{["two_mains", :regions, "footer", :role], {:duplicate_landmark, :main, "main"}}]}

    # No main: named by the layer that masked it away.
    gone = layer(name: :gone, mask: [[:regions, :main]], order: [:header, :sidebar, :footer])

    assert Template.stack(["site", "gone"], with_layers([gone])) ==
             {:error, [{["gone", :regions], :no_main}]}

    # A hidden main.
    hide = layer(name: :hide_main, regions: %{main: %{hidden: true}})

    assert Template.stack(["site", "hide_main"], with_layers([hide])) ==
             {:error, [{["hide_main", :regions, "main", :hidden], :hidden_main}]}

    # A landmark per role: a second banner, a nav without a label, a region role with
    # none, two complementary regions with one label.
    roles =
      layer(
        name: :roles,
        regions: %{
          footer: %{role: :banner},
          extra: %{role: :navigation},
          more: %{role: :region},
          a: %{role: :complementary, label: "Related"},
          b: %{role: :complementary, label: "Related"}
        },
        order: [:header, :sidebar, :main, :footer, :extra, :more, :a, :b]
      )

    assert Template.stack(["site", "roles"], with_layers([roles])) ==
             {:error,
              [
                {["roles", :regions, "b", :label], {:duplicate_label, :complementary, "a"}},
                {["roles", :regions, "extra", :label], {:label_required, :navigation}},
                {["roles", :regions, "footer", :role], {:duplicate_landmark, :banner, "header"}},
                {["roles", :regions, "more", :label], {:label_required, :region}}
              ]}

    # A nav that drops its label is named by the layer that dropped it.
    unlabel = layer(name: :unlabel, mask: [[:regions, :sidebar, :label]])

    assert Template.stack(["site", "unlabel"], with_layers([unlabel])) ==
             {:error,
              [{["unlabel", :regions, "sidebar", :label], {:label_required, :navigation}}]}

    # CSP-safe classes: a layer's unsafe class names it.
    unsafe = layer(name: :unsafe, regions: %{main: %{classes: ["fine"]}})
    assert {:ok, _} = Template.stack(["site", "unsafe"], with_layers([unsafe]))

    {:ok, bad} = Layer.new(name: :bad_class, on: :site, regions: %{main: %{classes: ["ok"]}})
    bad = %{bad | regions: %{"main" => %{classes: ["mw-grid"]}}}

    assert Template.stack(["site", "bad_class"], with_layers([bad])) ==
             {:error, [{["bad_class", :regions, "main", :classes, 0], {:type, :class}}]}

    # A template alone is a stack of one, so its own faults name it.
    registry =
      with_template(name: :lone, regions: [[name: :a, role: :main], [name: :b, role: :main]])

    assert Template.stack(["lone"], registry) ==
             {:error, [{["lone", :regions, "b", :role], {:duplicate_landmark, :main, "a"}}]}
  end

  @tag verifies: "stack-visual-order"
  test "DOM order equal to visual order, every area a region and every region an area" do
    areas = {:areas, template: [[:header, :header], [:sidebar, :main], [:footer, :footer]]}

    site_areas = [
      name: :grid_site,
      regions: [
        [name: :header, role: :banner],
        [name: :sidebar, role: :navigation, label: "Site"],
        [name: :main, role: :main],
        [name: :footer, role: :contentinfo]
      ],
      layout: areas
    ]

    swap = layer(name: :swap, on: :grid_site, order: [:header, :main, :sidebar, :footer])

    flip =
      layer(
        name: :flip,
        on: :grid_site,
        layout: {:areas, template: [[:header, :header], [:main, :sidebar], [:footer, :footer]]}
      )

    registry = with_template(site_areas, [swap, flip])
    assert {:ok, %Stacked{layout: {:areas, _}}} = Template.stack(["grid_site"], registry)

    assert Template.stack(["grid_site", "swap"], registry) ==
             {:error,
              [{["swap", :order], {:visual_order, ["header", "sidebar", "main", "footer"]}}]}

    assert Template.stack(["grid_site", "flip"], registry) ==
             {:error,
              [{["flip", :order], {:visual_order, ["header", "main", "sidebar", "footer"]}}]}

    # Both together agree again: the order and the layout say the same thing.
    assert {:ok, _} = Template.stack(["grid_site", "swap", "flip"], registry)

    # An area no region has, and a region no area holds.
    stray =
      layer(
        name: :stray,
        on: :grid_site,
        regions: %{aside: %{role: :complementary}},
        order: [:header, :sidebar, :main, :footer, :aside],
        layout: {:areas, template: [[:header, :ads], [:sidebar, :main], [:footer, :footer]]}
      )

    assert Template.stack(["grid_site", "stray"], with_template(site_areas, [stray])) ==
             {:error,
              [
                {["stray", :layout, :options, :template], {:unknown_region, "ads"}},
                {["stray", :regions, "aside"], {:no_area, "aside"}}
              ]}
  end

  @tag verifies: "stack-own-layer"
  test "a page's own layer sets declared params and fills fillable regions, and nothing else" do
    own = [params: [sidebar: :collapsed], regions: [main: [content: [surface: :overview]]]]
    assert {:ok, stacked} = Template.stack(["site"], @registry, own: own)
    assert stacked.own and stacked.params == %{"sidebar" => :collapsed}
    assert stacked.regions["main"].content == ["overview"]

    # The page's last word: over a layer's fill, with no collision.
    own = %{regions: %{sidebar: %{content: ["mine"]}}}

    assert {:ok, %Stacked{warnings: []} = stacked} =
             Template.stack(["site", "project_toc"], @registry, own: own)

    assert stacked.regions["sidebar"].content == ["mine"]

    assert %{layer: :own, value: ["mine"]} =
             Enum.find(
               Template.explain(stacked).leaves,
               &(&1.path == [:regions, "sidebar", :content])
             )

    # Outside its rights.
    assert Template.stack(["site"], @registry,
             own: %{
               mask: :all,
               regions: %{
                 header: %{content: ["x"]},
                 nowhere: %{content: ["x"]},
                 main: %{hidden: true, content: ["Not A Name"]}
               }
             }
           ) ==
             {:error,
              [
                {[:own, :mask], :not_allowed},
                {[:own, :regions, "header"], :not_fillable},
                {[:own, :regions, "main", :content, 0], {:type, :surface}},
                {[:own, :regions, "main", :hidden], :not_allowed},
                {[:own, :regions, "nowhere"], :not_fillable}
              ]}

    assert Template.stack(["site"], @registry, own: %{params: %{width: 3}}) ==
             {:error, [{[:own, :params, "width"], :unknown_param}]}

    assert Template.stack(["site"], @registry, own: %{params: %{sidebar: :sideways}}) ==
             {:error, [{[:own, :params, "sidebar"], {:enum, [:shown, :collapsed, :hidden]}}]}

    assert Template.stack(["site"], @registry, own: "main") == {:error, [{[:own], {:type, :map}}]}

    # stack/3's options.
    assert Template.stack(["site"], @registry, ownn: [], print: :yes) ==
             {:error, [{[:opts, :ownn], :unknown_key}, {[:opts, :print], {:type, :boolean}}]}

    assert Template.stack(["site"], @registry, :print) == {:error, [{[:opts], {:type, :keyword}}]}
  end

  @tag verifies: "stack-print"
  test "print hides every region but main and opens disclosures, or is the template's own" do
    assert {:ok, stacked} = Template.stack(["site", "project_toc"], @registry, print: true)
    assert stacked.print and stacked.disclosures == :open

    for {name, region} <- stacked.regions,
        do: assert(region.hidden == (region.role != :main), name)

    # Above the page's own layer, which still fills main.
    own = %{regions: %{main: %{content: ["overview"]}}}
    assert {:ok, stacked} = Template.stack(["site"], @registry, own: own, print: true)
    assert stacked.regions["main"].content == ["overview"] and not stacked.regions["main"].hidden
    assert stacked.regions["sidebar"].hidden

    assert {:ok, %Stacked{print: false, disclosures: :default}} =
             Template.stack(["site"], @registry, print: false)

    # A template's own print layer stands in place of the automatic one.
    blog = Registry.new!([Macaw.Test.BlogPackage])
    assert {:ok, stacked} = Template.stack(["blog"], blog, print: true)
    assert stacked.regions["main"].classes == ["print"] and stacked.disclosures == :default

    # A print layer is validated whole like any stack: one that hides main fails, named.
    {:ok, blog_template} = Registry.template(blog, :blog)

    bad =
      %{
        blog
        | layers: %{
            "blog_print" => layer(name: :blog_print, on: :blog, regions: %{main: %{hidden: true}})
          }
      }

    assert {:ok, _} = Template.stack(["blog"], bad)

    assert Template.stack(["blog"], bad, print: true) ==
             {:error, [{["blog_print", :regions, "main", :hidden], :hidden_main}]}

    assert blog_template.print == "blog_print"
  end

  @tag verifies: "stack-kinds"
  test "a cell's kind follows its region, and the region allows it" do
    {:ok, stacked} = Template.stack(["site"], @registry)

    assert Template.placement(stacked, :sidebar) ==
             {:ok, [kind: :navigation, kinds: [:navigation, :control]]}

    assert Template.placement(stacked, "main") ==
             {:ok, [kind: :content, kinds: Macaw.Component.kinds()]}

    assert Template.placement(stacked, :nowhere) ==
             {:error, [{[:region], {:unknown_region, "nowhere"}}]}

    {:ok, own} =
      Region.new(name: :tools, role: :navigation, label: "Tools", kinds: [:control, :navigation])

    assert Region.kinds(own) == [:control, :navigation]

    {:ok, surface} =
      Surface.new(
        name: "menu",
        cells: [
          %{name: "note", component: "test.note"},
          %{name: "hooked", component: "test.hooked"}
        ]
      )

    {:ok, nav} = Template.placement(stacked, :sidebar)
    {:ok, main} = Template.placement(stacked, :main)

    # In the sidebar, a cell naming no kind takes :navigation: the note offers it, the
    # hooked component doesn't.
    assert Surface.validate(surface, @registry, %{}, nav) ==
             {:error, [{[:cells, "hooked", :kind], {:kind_not_offered, :navigation, [:content]}}]}

    # In main, both take :content; validate/3 is the same as an unplaced surface.
    assert {:ok, validated} = Surface.validate(surface, @registry, %{}, main)
    assert validated.cells["note"].kind == :content
    assert {:ok, ^validated} = Surface.validate(surface, @registry, %{})

    # A kind the region doesn't allow.
    {:ok, content} =
      Surface.new(name: "menu", cells: [%{name: "note", component: "test.note", kind: :content}])

    assert Surface.validate(content, @registry, %{}, nav) ==
             {:error,
              [{[:cells, "note", :kind], {:kind_not_allowed, :content, [:navigation, :control]}}]}

    {:ok, alone} = Surface.new(name: "menu", cells: [%{name: "note", component: "test.note"}])
    {:ok, navigation} = Surface.validate(alone, @registry, %{}, nav)

    assert navigation.cells["note"].kind == :navigation

    # The placement's own faults.
    assert Surface.validate(surface, @registry, %{}, kind: :poster, kinds: [], size: 1) ==
             {:error,
              [
                {[:placement, :kind], {:enum, Macaw.Component.kinds()}},
                {[:placement, :kinds], {:type, :kinds}},
                {[:placement, :size], :unknown_key}
              ]}

    assert Surface.validate(surface, @registry, %{}, :nav) ==
             {:error, [{[:placement], {:type, :keyword}}]}
  end
end
