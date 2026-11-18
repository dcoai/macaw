defmodule Macaw.ExportsTest do
  # Exports and mirrors (spec/03 §5): the placement declares what a surface makes public,
  # and another surface reads it only through a mirror the page resolves.
  use ExUnit.Case, async: true

  alias Macaw.{Page, Registry, State, Surface}
  alias Macaw.State.Source
  alias Macaw.Test.Rows

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.TemplatePackage])
  @sources %{"services" => {%Rows{}, nil}}

  defp health(more \\ []) do
    Surface.new(
      Keyword.merge(
        [
          name: "health",
          layout: {:stack, order: ["t"]},
          state: %{
            "filter" => %{type: :category, values: ["api", "db"]},
            "note" => %{type: :text}
          },
          exports: %{"service" => "filter", "picked" => "selection"},
          cells: %{
            "t" => %{component: "macaw.table", source: "services", exports: %{"sort" => "sort"}}
          }
        ],
        more
      )
    )
  end

  defp notes(from, more \\ %{}) do
    Surface.new(
      name: "notes",
      layout: {:stack, order: ["n"]},
      state: %{"service" => Map.merge(%{type: :category, from: from}, more)},
      cells: %{
        "n" => %{
          component: "macaw.table",
          source: "services",
          params: %{"service" => {:state, "service"}}
        }
      }
    )
  end

  defp page(surfaces) do
    {:ok, page} =
      Page.new(
        name: "p",
        path: "/p",
        title: "P",
        h1: "P",
        template: ["site"],
        regions: %{"main" => Enum.map(surfaces, & &1.name)}
      )

    Page.validate(page, @registry,
      surfaces: Map.new(surfaces, &{&1.name, &1}),
      sources: %{
        "services" => {%Rows{params: %{"service" => %{type: :category, default: "api"}}}, nil}
      }
    )
  end

  @tag verifies: "exports-declare"
  test "a surface's and a cell's exports build, validate and round-trip, written only when not empty" do
    assert {:ok, surface} = health()
    assert surface.exports == %{"service" => "filter", "picked" => "selection"}
    assert surface.cells["t"].exports == %{"sort" => "sort"}

    assert {:ok, v} = Surface.validate(surface, @registry, @sources)
    assert v.exports == %{"service" => "filter", "picked" => "selection", "sort" => "t.sort"}

    assert {:ok, ^surface} = Surface.from_map(Surface.to_map(surface))
    assert {:ok, json} = Surface.to_json(surface)
    assert {:ok, ^surface} = Surface.from_json(json)

    {:ok, bare} =
      Surface.new(
        name: "b",
        cells: %{"t" => %{component: "macaw.table", place: %{x: 0, y: 0, w: 1, h: 1}}}
      )

    node = Surface.to_map(bare).surface
    refute Map.has_key?(node, :exports)
    refute Map.has_key?(node.cells["t"], :exports)
  end

  @tag verifies: "exports-declare"
  test "every bad export is a fault at its path, all at once" do
    assert {:error, faults} =
             Surface.new(
               name: "s",
               layout: {:stack, order: ["a", "b"]},
               exports: %{"Bad" => "x", "ok" => "Not A Path", "sort" => "a.sort"},
               cells: %{
                 "a" => %{component: "macaw.table", exports: %{"sort" => "sort"}},
                 "b" => %{component: "macaw.table", exports: 3}
               }
             )

    assert {[:exports, "Bad"], {:type, :name}} in faults
    assert {[:exports, "ok"], {:type, :name}} in faults
    assert {[:cells, "a", :exports, "sort"], {:duplicate, "sort"}} in faults
    assert {[:cells, "b", :exports], {:type, :map}} in faults

    assert {:error, faults} =
             Surface.new(
               name: "s",
               exports: [],
               cells: %{
                 "a" => %{
                   component: "x",
                   exports: %{"x" => "Bad"},
                   place: %{x: 0, y: 0, w: 1, h: 1}
                 }
               }
             )

    assert {[:exports], {:type, :map}} in faults
    assert {[:cells, "a", :exports, "x"], {:type, :name}} in faults

    {:ok, unknown} =
      health(
        state: %{"hover" => %{type: :number, scope: :local}},
        exports: %{"gone" => "missing", "hover" => "hover"},
        cells: %{
          "t" => %{component: "macaw.table", source: "services", exports: %{"x" => "nope"}}
        }
      )

    assert {:error, faults} = Surface.validate(unknown, @registry, @sources)
    assert {[:exports, "gone"], {:unknown_state, "missing"}} in faults
    assert {[:exports, "hover"], {:local_state, "hover"}} in faults
    assert {[:cells, "t", :exports, "x"], {:unknown_state, "t.nope"}} in faults
  end

  @tag verifies: "exports-mirror"
  test "a mirror declares its export, round-trips as $export, starts nil and is bound as any state" do
    assert {:ok, surface} = notes({:export, :health, "service"})
    mirror = surface.state["service"]
    assert %Source{persist: false, snapshot: false} = mirror
    assert Map.get(mirror, :from) == {:export, "health", "service"}

    assert {:ok, json} = Surface.to_json(surface)
    assert json =~ ~s("$export":["health","service"])
    assert {:ok, ^surface} = Surface.from_json(json)
    assert {:ok, ^surface} = Surface.from_map(Surface.to_map(surface))

    sources = %{
      "services" => {%Rows{params: %{"service" => %{type: :category, default: "api"}}}, nil}
    }

    assert {:ok, v} = Surface.validate(surface, @registry, sources)

    assert v.cells["n"].slots |> Map.values() |> hd() |> Map.fetch!(:bound) == %{
             "service" => "service"
           }

    assert {:ok, state} = State.new(v)
    assert State.get(state, "service") == {:ok, nil}
  end

  @tag verifies: "exports-mirror"
  test "a mirror's initial, scope, persist, snapshot and a bad from are faults, and so is a set of it" do
    assert {:error, faults} =
             Source.new(
               type: :text,
               from: {:export, "a", "b"},
               initial: "x",
               scope: :page,
               persist: true,
               snapshot: true
             )

    assert faults == [
             {[:initial], :mirrored},
             {[:persist], :mirrored},
             {[:scope], :mirrored},
             {[:snapshot], :mirrored}
           ]

    assert {:error, [{[:from], {:type, :export}}]} =
             Source.new(type: :text, from: {:export, "A", "b"})

    assert {:error, [{[:from], {:type, :export}}]} =
             Source.new(type: :text, from: "health.service")

    assert {:ok, %Source{persist: false}} =
             Source.new(type: :text, from: {:export, "a", "b"}, persist: false)

    {:ok, surface} =
      Surface.new(
        name: "notes",
        layout: {:stack, order: ["t"]},
        state: %{"service" => %{type: :text, from: {:export, "health", "service"}}},
        cells: %{
          "t" => %{
            component: "macaw.table",
            source: "services",
            actions: [%{on: "sort", set: "service", value: {:event, :value}}]
          }
        }
      )

    assert {:error, faults} = Surface.validate(surface, @registry, @sources)
    assert {[:cells, "t", :actions, 0, :set], {:mirrored, "service"}} in faults
  end

  @tag verifies: "exports-mirror"
  test "page validation binds a mirror to an export and refuses an internal, an unknown and a mismatch" do
    {:ok, health} = health()
    {:ok, good} = notes({:export, "health", "service"}, %{values: ["api", "db", "web"]})
    assert {:ok, _validated} = page([health, good])

    {:ok, picked} = notes({:export, "health", "picked"})
    assert {:ok, _validated} = page([health, picked])

    at = [:regions, "main", 1, :state, "service", :from]

    for {from, more, reason} <- [
          {{:export, "health", "filter"}, %{}, {:not_exported, "health", "filter"}},
          {{:export, "health", "window"}, %{}, {:not_exported, "health", "window"}},
          {{:export, "health", "nothing"}, %{}, {:unknown_export, "health", "nothing"}},
          {{:export, "elsewhere", "service"}, %{}, {:unknown_surface, "elsewhere"}},
          {{:export, "health", "service"}, %{values: ["api"]},
           {:export_values, "health", "service"}}
        ] do
      {:ok, notes} = notes(from, more)
      assert {:error, faults} = page([health, notes])
      assert {at, reason} in faults
    end

    {:ok, health_text} = health(state: %{"filter" => %{type: :text}, "note" => %{type: :text}})
    {:ok, notes} = notes({:export, "health", "service"})
    assert {:error, faults} = page([health_text, notes])
    assert {at, {:export_type, "health", "service", :text, :category}} in faults

    {:ok, windowed} = health(exports: %{"service" => "filter", "w" => "window"})
    {:ok, notes} = notes({:export, "health", "w"})
    assert {:error, faults} = page([windowed, notes])
    assert {at, {:export_type, "health", "w", :window, :category}} in faults
  end
end
