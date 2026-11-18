defmodule Macaw.TemplateKitTest do
  # The template kit (spec/12 §2.1).
  use ExUnit.Case, async: true

  alias Macaw.Registry
  alias Macaw.Template.{Kit, Layer}

  @registry Registry.new!([Macaw.Test.TemplatePackage, Macaw.Test.BlogPackage])

  defp only(layers) do
    %{@registry | layers: Map.new(layers, &{&1.name, &1})}
  end

  defp layer(keys) do
    {:ok, layer} = Layer.new(Keyword.put_new(keys, :on, :site))
    layer
  end

  @tag verifies: "template-kit"
  test "the kit passes a good template and fails a bad one, naming its stack and layer" do
    # A good template and its print layer, alone and in print.
    assert Kit.check(@registry, "blog") == :ok
    assert Kit.check(@registry, :blog, stacks: [["blog_print"]]) == :ok

    # The site with only its good layers, alone, together and in print.
    good =
      for name <- ["full_width", "project_toc", "project_news", "aside"],
          do: elem(Registry.layer(@registry, name), 1)

    registry = only(good)

    assert Kit.check(registry, "site",
             stacks: [["project_news", "project_toc"], ["aside", "full_width"]]
           ) == :ok

    # A stack the site uses that collides.
    assert Kit.check(registry, "site", stacks: [["project_toc", "project_news"]]) ==
             {:error,
              for print <- [false, true] do
                %{
                  stack: ["site", "project_toc", "project_news"],
                  print: print,
                  faults: [
                    {["project_news", :regions, "sidebar", :content], {:collision, "project_toc"}}
                  ]
                }
              end}

    # Two mains, a hidden main and an order that isn't the visual order, each named.
    two = layer(name: :two_mains, regions: %{footer: %{role: :main}})
    hide = layer(name: :hide_main, regions: %{main: %{hidden: true}})

    assert {:error, failures} = Kit.check(only([two, hide]), "site")

    assert failures == [
             %{
               stack: ["site", "hide_main"],
               print: false,
               faults: [{["hide_main", :regions, "main", :hidden], :hidden_main}]
             },
             %{
               stack: ["site", "hide_main"],
               print: true,
               faults: [{["hide_main", :regions, "main", :hidden], :hidden_main}]
             },
             %{
               stack: ["site", "two_mains"],
               print: false,
               faults: [
                 {["two_mains", :regions, "footer", :role], {:duplicate_landmark, :main, "main"}}
               ]
             },
             %{
               stack: ["site", "two_mains"],
               print: true,
               faults: [
                 {["two_mains", :regions, "footer", :role], {:duplicate_landmark, :main, "main"}}
               ]
             }
           ]

    {:ok, areas} =
      Macaw.Template.new(
        name: :grid,
        regions: [[name: :top, role: :banner], [name: :main, role: :main]],
        layout: {:areas, template: [[:top], [:main]]}
      )

    swap = layer(name: :swap, on: :grid, order: [:main, :top])
    registry = %{only([swap]) | templates: Map.put(@registry.templates, "grid", areas)}

    assert {:error,
            [
              %{
                stack: ["grid", "swap"],
                print: false,
                faults: [{["swap", :order], {:visual_order, ["top", "main"]}}]
              }
              | _
            ]} =
             Kit.check(registry, "grid")

    # A check set's faults fail the stacks it judges, and only those that pass.
    collapsed = elem(Registry.layer(@registry, :collapsed), 1)

    assert Kit.check(only([collapsed]), "site", sets: [Macaw.Test.NoFixedRegions]) ==
             {:error,
              for print <- [false, true] do
                %{
                  stack: ["site", "collapsed"],
                  print: print,
                  faults: [{["collapsed", :regions, "sidebar", :collapse], :fixed}]
                }
              end}

    # Never a raise: an unknown template, bad options and a registry that isn't one.
    assert Kit.check(@registry, "nowhere") ==
             {:error,
              [
                %{
                  stack: ["nowhere"],
                  print: false,
                  faults: [{[:names, 0], {:unknown_template, "nowhere"}}]
                }
              ]}

    assert Kit.check(@registry, "blog", strict: true, stacks: :all, sets: [String]) ==
             {:error,
              [
                %{
                  stack: [],
                  print: false,
                  faults: [
                    {[:opts, :sets], {:type, :sets}},
                    {[:opts, :stacks], {:type, :stacks}},
                    {[:opts, :strict], :unknown_key}
                  ]
                }
              ]}

    assert Kit.check(@registry, "blog", :all) ==
             {:error, [%{stack: [], print: false, faults: [{[:opts], {:type, :keyword}}]}]}

    assert Kit.check(%{}, "blog") ==
             {:error, [%{stack: [], print: false, faults: [{[:registry], {:type, :registry}}]}]}

    # An unknown layer in a listed stack fails that stack by position.
    assert {:error,
            [%{stack: ["blog", "ghost"], faults: [{[:names, 1], {:unknown_layer, "ghost"}}]} | _]} =
             Kit.check(@registry, "blog", stacks: [["ghost"]])
  end
end
