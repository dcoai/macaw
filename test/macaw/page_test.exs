defmodule Macaw.PageTest do
  # The page value: its document, its validation and its params (spec/06 §1, §5).
  use ExUnit.Case, async: true

  alias Macaw.{Page, Registry, Surface}
  alias Macaw.Test.Rows

  doctest Macaw.Page

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.TemplatePackage])

  @attrs [
    name: "service",
    path: "/service/:service",
    title: "Service",
    h1: "Service status",
    template: ["site", "project_toc"],
    regions: %{"main" => ["overview", %{surface: "detail"}], "sidebar" => [:masthead]},
    params: %{
      "service" => %{type: :category, values_from: "services.name"},
      "since" => %{type: :time, default: ~U[2026-01-01 00:00:00Z]},
      "where" => %{type: :point, default: {1.5, 2}},
      "limit" => %{type: :number, values: [10, 25], default: 10, doc: "rows"},
      "order" => %{type: :category, values: [:asc, :desc], default: nil}
    }
  ]

  defp page(attrs \\ []), do: Page.new(Keyword.merge(@attrs, attrs))

  defp surface(name, cells \\ [{"macaw.table", source: "services"}]),
    do: Surface.build!(name, cells: cells)

  # The masthead sits in the navigation sidebar, so its cell takes :navigation, which the
  # note offers (spec/06 §2.6).
  defp surfaces do
    ["overview", "detail"]
    |> Map.new(&{&1, surface(&1)})
    |> Map.put("masthead", surface("masthead", ["test.note"]))
  end

  defp sources, do: %{"services" => {%Rows{}, nil}}

  defp env(more \\ []), do: Keyword.merge([surfaces: surfaces(), sources: sources()], more)

  @tag verifies: "page-new"
  test "a page builds from its keys with its defaults, a fill given as names or maps" do
    assert {:ok, page} = page()
    assert page.regions["main"] == [%{surface: "overview"}, %{surface: "detail"}]
    assert page.regions["sidebar"] == [%{surface: "masthead"}]
    assert page.template == ["site", "project_toc"]
    assert page.params["service"] == %{type: :category, values_from: "services.name"}
    assert page.params["order"].values == [:asc, :desc]

    assert {:ok, bare} =
             Page.new(name: :home, path: "/", title: "Home", h1: "Home", template: [:site])

    assert bare.regions == %{} and bare.params == %{}
    assert bare.name == "home" and bare.template == ["site"]
  end

  @tag verifies: "page-new"
  test "every bad key of a page is a fault at once by path, and no atom is made" do
    assert {:error, faults} =
             Page.new(
               name: "Bad Name",
               path: "/a//b",
               title: 3,
               template: ["site", "Bad", "site"],
               regions: %{
                 "main" => [],
                 "Bad Region" => ["x"],
                 "aside" => [%{surface: nil, x: 1}, 7]
               },
               params: %{"p" => %{type: :term}, "Bad" => %{type: :text}},
               extra: true
             )

    assert {[:extra], :unknown_key} in faults
    assert {[:name], {:type, :name}} in faults
    assert {[:path], {:type, :path}} in faults
    assert {[:title], {:type, :string}} in faults
    assert {[:h1], :required} in faults
    assert {[:template, 1], {:type, :name}} in faults
    assert {[:template, 2], {:duplicate, "site"}} in faults
    assert {[:regions, "main"], {:type, :list}} in faults
    assert {[:regions, "Bad Region"], {:type, :name}} in faults
    assert {[:regions, "aside", 0, :surface], {:type, :name}} in faults
    assert {[:regions, "aside", 0, :x], :unknown_key} in faults
    assert {[:regions, "aside", 1], {:type, :entry}} in faults

    assert {[:params, "p", :type], {:enum, [:time, :number, :category, :text, :color, :point]}} in faults

    assert {[:params, "Bad"], {:type, :name}} in faults

    assert {:error, faults} =
             Page.new(
               name: "p",
               path: "/a/:x/:x/:y",
               title: "T",
               h1: "H",
               template: [],
               params: %{"x" => %{type: :text}}
             )

    assert {[:path], {:duplicate, "x"}} in faults
    assert {[:path], {:undeclared_param, "y"}} in faults
    assert {[:template], {:type, {:list, :name}}} in faults

    assert {:error, [{[], {:type, :map}}]} = Page.new("page")

    spelling = "page_atom_never_made_#{System.unique_integer([:positive])}"

    assert {:ok, _page} =
             Page.new(name: spelling, path: "/", title: "T", h1: "H", template: [spelling])

    assert_raise ArgumentError, fn -> String.to_existing_atom(spelling) end
  end

  @tag verifies: "page-forms"
  test "a page round-trips through its map and JSON forms, its params' terms as they are" do
    {:ok, page} = page()

    assert Page.from_map(Page.to_map(page)) == {:ok, page}
    assert {:ok, json} = Page.to_json(page)
    assert Page.from_json(json, vocabulary: %{atoms: [:asc, :desc]}) == {:ok, page}

    {:ok, bare} = Page.new(name: "home", path: "/", title: "Home", h1: "Home", template: ["site"])
    refute Map.has_key?(Page.to_map(bare).page, :regions)
    refute Map.has_key?(Page.to_map(bare).page, :params)
    assert {:ok, bare_json} = Page.to_json(bare)
    assert Page.from_json(bare_json) == {:ok, bare}
  end

  @tag verifies: "page-forms"
  test "the gates refuse a newer version, a limit and an unknown key, every fault by path from the document" do
    {:ok, page} = page()
    map = Page.to_map(page)

    assert {:error, [{[], {:newer_schema, 99, 1}}]} = Page.from_map(%{map | version: 99})
    assert {:error, faults} = Page.from_map(Map.put(map, :extra, 1))
    assert {[:extra], :unknown_key} in faults

    assert {:error, faults} =
             Page.from_map(put_in(map, [:page, :regions], %{"main" => [%{surface: 1}]}))

    assert {[:page, :regions, "main", 0, :surface], {:type, :name}} in faults

    {:ok, json} = Page.to_json(page)
    assert {:error, _faults} = Page.from_json(json, limits: [bytes: 10])

    assert {:error, _faults} =
             Page.from_json(String.replace(json, "\"$version\":1", "\"$version\":99"))

    # An atom the reader isn't given is refused at its path by its spelling.
    assert {:error, faults} = Page.from_json(json)

    assert Enum.any?(
             faults,
             &match?({[:page, :params, "order", :values, _], {:unknown_atom, _}}, &1)
           )
  end

  @tag verifies: "page-validate"
  test "a page of a stack and known surfaces validates, its regions in flow order and its plan the union" do
    {:ok, page} = page()

    assert {:ok, v} = Page.validate(page, @registry, env())
    assert is_struct(v, Page.Validated)
    assert Enum.map(v.regions["main"], & &1.surface.name) == ["overview", "detail"]
    assert Enum.map(v.regions["sidebar"], & &1.surface.name) == ["masthead"]
    assert v.stack.regions["main"].role == :main
    assert v.stack.regions["sidebar"].role == :navigation

    {table_sheet, _css} = Surface.stylesheet(hd(v.regions["main"]))
    assert v.plan.observes == [:activate, :select]
    assert table_sheet in v.plan.stylesheets
    assert v.plan.stylesheets == Enum.uniq(Enum.sort(v.plan.stylesheets))
    assert v.plan.proxy_routes == []
  end

  @tag verifies: "page-validate"
  test "a bad env is a fault by key with nothing of the page judged" do
    {:ok, page} = page(regions: %{"aside" => ["nowhere"]})

    assert Page.validate(page, @registry, %{}) == {:error, [{[], {:type, :keyword}}]}

    assert Page.validate(page, @registry, surfaces: [], extra: 1) ==
             {:error,
              [{[:extra], :unknown_key}, {[:sources], :required}, {[:surfaces], {:type, :map}}]}
  end

  @tag verifies: "page-validate-faults"
  test "no main, an unknown surface, a surface named twice and a surface's own faults are faults at their paths" do
    bad = Surface.build!("broken", cells: [{"no.such", source: "services"}])

    {:ok, page} =
      page(
        regions: %{
          "aside" => ["overview", "ghost", "broken"],
          "footer" => ["overview", "odd"]
        }
      )

    env = env(surfaces: Map.merge(surfaces(), %{"broken" => bad, "odd" => %{name: "odd"}}))
    assert {:error, faults} = Page.validate(page, @registry, env)

    assert {[:regions], :main_required} in faults
    assert {[:regions, "aside", 1, :surface], {:unknown_surface, "ghost"}} in faults

    assert {[:regions, "aside", 2, :cells, "such_services", :component],
            {:unknown_component, "no.such"}} in faults

    assert {[:regions, "footer", 0, :surface], {:duplicate, "overview"}} in faults
    assert {[:regions, "footer", 1, :surface], {:bad_surface, "odd"}} in faults
  end

  @tag verifies: "page-validate-faults"
  test "two mains, a missing h1 and an unknown or unfillable region are faults at their paths" do
    # A stack with two mains is the stack's fault, named by the layer at fault.
    {:ok, two} =
      Macaw.Template.Layer.new(
        name: :two_mains,
        on: :site,
        regions: %{footer: %{role: :main, fillable: true}}
      )

    registry = %{@registry | layers: Map.put(@registry.layers, "two_mains", two)}

    {:ok, page} =
      page(
        template: ["site", "two_mains"],
        regions: %{"main" => ["overview"], "footer" => ["detail"]}
      )

    assert Page.validate(page, registry, env()) ==
             {:error,
              [
                {[:template, "two_mains", :regions, "footer", :role],
                 {:duplicate_landmark, :main, "main"}}
              ]}

    # Fills: a region the stack lacks and one it doesn't declare fillable.
    {:ok, page} =
      page(regions: %{"main" => ["overview"], "header" => ["detail"], "nowhere" => ["masthead"]})

    assert Page.validate(page, @registry, env()) ==
             {:error,
              [
                {[:regions, "header"], {:not_fillable, "header"}},
                {[:regions, "nowhere"], {:unknown_region, "nowhere"}}
              ]}

    # A cell naming no kind takes its region's: in the sidebar, the table can't render as
    # navigation.
    {:ok, page} = page(regions: %{"main" => ["overview"], "sidebar" => ["detail"]})

    assert Page.validate(page, @registry, env()) ==
             {:error,
              [
                {[:regions, "sidebar", 0, :cells, "table_services", :kind],
                 {:kind_not_offered, :navigation, [:content]}}
              ]}

    assert Page.new(Keyword.delete(@attrs, :h1)) == {:error, [{[:h1], :required}]}
  end

  @tag verifies: "page-params"
  test "params build as parameters, every bad key a fault at its path" do
    assert {:error, faults} =
             page(
               params: %{
                 "service" => %{type: :category, default: "api"},
                 "a" => %{type: :number, default: "x", bindable: true, legal_for: nil},
                 "b" => %{type: :category, values: ["x"], values_from: "services.name"},
                 "c" => %{type: :category, values_from: "services"},
                 "d" => [type: :text, doc: 3],
                 "e" => %{}
               }
             )

    assert {[:params, "service", :default], :path_param} in faults
    assert {[:params, "a", :default], {:type, :number}} in faults
    assert {[:params, "a", :bindable], :unknown_key} in faults
    assert {[:params, "a", :legal_for], :unknown_key} in faults
    assert {[:params, "b", :values_from], :values_and_values_from} in faults
    assert {[:params, "c", :values_from], {:type, :values_from}} in faults
    assert {[:params, "d", :doc], {:type, :string}} in faults
    assert {[:params, "e", :type], :required} in faults
  end

  @tag verifies: "page-params"
  test "match/2 reads a matching path's params, decoded, and params/2 reads text by type" do
    {:ok, page} = page()

    assert Page.match(page, "/service/api%2Fv2") == {:ok, %{"service" => "api/v2"}}
    assert Page.match(page, "/service") == :error
    assert Page.match(page, "/service/") == :error
    assert Page.match(page, "/other/api") == :error
    assert Page.match(page, "/service/bad%zz") == :error
    assert Page.match(page, 3) == :error

    {:ok, root} = Page.new(name: "home", path: "/", title: "H", h1: "H", template: ["site"])
    assert Page.match(root, "/") == {:ok, %{}}
    assert Page.match(root, "/x") == :error

    {:ok, path_params} = Page.match(page, "/service/api")

    assert Page.params(
             page,
             Map.merge(path_params, %{
               "since" => "2026-02-01T00:00:00Z",
               "where" => "3,4",
               "limit" => "25",
               "order" => "desc",
               "sort" => "x"
             })
           ) ==
             {:ok,
              %{
                "service" => "api",
                "since" => ~U[2026-02-01 00:00:00Z],
                "where" => {3, 4},
                "limit" => 25,
                "order" => :desc
              }}

    # Defaults fill what isn't given, the empty string among them; terms are judged as they are.
    assert {:ok, read} =
             Page.params(page, %{"service" => "api", "limit" => "", service: "ignored"})

    assert read["limit"] == 10 and read["order"] == nil and read["where"] == {1.5, 2}
    assert {:ok, %{"limit" => 25}} = Page.params(page, %{"service" => "api", "limit" => 25})
  end

  @tag verifies: "page-params-refused"
  test "an illegal param is refused as not found, by name, before anything renders" do
    {:ok, page} = page()

    assert Page.params(page, %{"limit" => "7", "since" => "yesterday", "where" => 5}) ==
             {:not_found,
              [
                {["limit"], {:enum, [10, 25]}},
                {["service"], :required},
                {["since"], {:type, :time}},
                {["where"], {:type, :point}}
              ]}

    assert Page.params(page, "service=api") == {:not_found, [{[], {:type, :map}}]}

    # values_from is judged by type alone; its check against the source is #370's.
    assert {:ok, %{"service" => "anything"}} = Page.params(page, %{"service" => "anything"})
    assert Page.values_from(page) == %{"service" => {"services", "name"}}
  end
end
