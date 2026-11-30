defmodule Macaw.SurfaceTest do
  # The surface document and its cells (spec/06 §3.1, §3.2).
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.Layers.Fragment
  alias Macaw.Surface
  alias Macaw.Surface.Cell

  doctest Macaw.Surface

  @place %{x: 0, y: 0, w: 6, h: 2}

  defp surface(attrs \\ []) do
    {:ok, s} =
      Surface.new(
        Keyword.merge(
          [
            name: "ops",
            title: "Operations",
            cells: %{
              "latency" => %{
                component: "macaw.table",
                settings: %{"caption" => "Latency", "title" => "spelled like a key"},
                slots: %{
                  "rows" => %{
                    source: "latency",
                    fields: %{"x" => "t", "y" => ["p50", "p99"]},
                    params: %{"agg" => "max"}
                  }
                },
                place: @place
              },
              "title" => %{component: "macaw.table", kind: "content", place: %{@place | x: 6}}
            }
          ],
          attrs
        )
      )

    s
  end

  @tag verifies: "surface-new"
  test "a surface builds from its keys, title and layout defaulted" do
    assert %Surface{name: "ops", title: "Operations", layout: :grid} = surface()

    assert {:ok, %Surface{title: nil, layout: :grid}} =
             Surface.new(name: :ops, cells: %{latency: %{component: :x, place: @place}})

    assert {:ok, %Surface{cells: %{"latency" => %Cell{component: "x"}}}} =
             Surface.new(%{name: "ops", cells: %{"latency" => %{component: "x", place: @place}}})
  end

  @tag verifies: "surface-new"
  test "every fault of a bad surface at once, by path; no atom made from a name" do
    assert {:error, faults} =
             Surface.new(
               name: "Ops Board",
               title: "",
               tint_scheme: 1,
               cells: %{
                 "Bad Name" => %{component: "x", place: @place},
                 "a" => %{place: @place},
                 "b" => %{component: "x"}
               }
             )

    assert faults == [
             {[:cells, "Bad Name"], {:type, :name}},
             {[:cells, "a", :component], :required},
             {[:cells, "b", :place], :required},
             {[:name], {:type, :name}},
             {[:tint_scheme], :unknown_key},
             {[:title], {:type, :string}}
           ]

    assert Surface.new(cells: %{}) == {:error, [{[:cells], :empty}, {[:name], :required}]}

    # A layout is a name or {name, options}; which names exist is the registry's (§3.3).
    for bad <- [7, {:grid, 7}, {:grid, [1]}, ""] do
      assert {:error, [{[:layout | _], _}]} =
               Surface.new(
                 name: "ops",
                 layout: bad,
                 cells: %{"a" => %{component: "x", place: @place}}
               )
    end

    assert Surface.new(name: "a") == {:error, [{[:cells], :required}]}

    name = "never_an_atom_#{System.unique_integer([:positive])}"

    assert {:ok, _} =
             Surface.new(
               name: "ops",
               cells: %{name => %{component: name, settings: %{name => name}, place: @place}}
             )

    assert_raise ArgumentError, fn -> String.to_existing_atom(name) end
  end

  @tag verifies: "cells-shape"
  test "a cell builds with its defaults, kind from an atom or its spelling, values as given" do
    assert {:ok, %Cell{kind: nil, settings: %{}, slots: %{}, place: nil}} =
             Cell.new(component: "x")

    assert {:ok, %Cell{kind: :navigation}} = Cell.new(component: "x", kind: "navigation")
    assert {:ok, %Cell{kind: :control}} = Cell.new(component: :x, kind: :control)

    assert Cell.keys() == [
             :component,
             :kind,
             :settings,
             :preset,
             :slots,
             :source,
             :fields,
             :params,
             :place,
             :actions,
             :exports,
             :panes
           ]

    assert {:ok,
            %Cell{
              slots: %{"rows" => %{source: "s", fields: %{"y" => ["a", "b"]}, params: %{}}},
              settings: %{"n" => %{deep: [1, nil, true]}, "when" => ~U[2026-10-28 00:00:00Z]}
            }} =
             Cell.new(
               component: "x",
               slots: %{rows: %{source: :s, fields: %{y: [:a, "b"]}}},
               settings: %{n: %{deep: [1, nil, true]}, when: ~U[2026-10-28 00:00:00Z]}
             )
  end

  @tag verifies: "cells-shape"
  test "every fault of a bad cell at its path" do
    assert {:error, faults} =
             Cell.new(
               kind: :widget,
               settings: %{"when" => ~U[2026-10-28 00:00:00Z], 1 => :alice},
               slots: %{
                 "rows" => %{fields: %{"x" => 1}, params: [p: 1], tint: 1},
                 "other" => :nope
               },
               place: %{x: 0, y: "0", w: 6, depth: 1},
               extra: 1
             )

    assert faults == [
             {[:component], :required},
             {[:extra], :unknown_key},
             {[:kind], {:unknown_kind, :widget}},
             {[:place, :depth], :unknown_key},
             {[:place, :h], :required},
             {[:place, :y], {:type, :integer}},
             {[:settings, 1], {:type, :name}},
             {[:slots, "other"], {:type, :map}},
             {[:slots, "rows", :fields, "x"], {:type, :name}},
             {[:slots, "rows", :params], {:type, :map}},
             {[:slots, "rows", :source], :required},
             {[:slots, "rows", :tint], :unknown_key}
           ]
  end

  @tag verifies: "surface-forms"
  test "a surface round-trips through its map and JSON forms, names that spell keys included" do
    s = surface()
    assert Surface.from_map(Surface.to_map(s)) == {:ok, s}
    assert {:ok, json} = Surface.to_json(s)
    assert Surface.from_json(json) == {:ok, s}
    assert %{"$version" => 1, "surface" => %{"cells" => %{"title" => _}}} = JSON.decode!(json)
    assert Surface.current() == 1
  end

  # A cell as a document spells it, JSON-holdable, with any of its keys missing or wrong.
  defp document_cell do
    gen all(
          component <- one_of([constant("x"), constant(1), constant(nil)]),
          kind <- member_of(["content", "nope", 1, %{"$atom" => "content"}, %{"$atom" => "nope"}]),
          place <-
            one_of([
              constant(%{"x" => 0, "y" => 0, "w" => 1, "h" => 1}),
              constant(%{"x" => "0", "y" => 0, "w" => 1}),
              constant(%{"x" => 0, "y" => 0, "w" => 1, "h" => 1, "depth" => 1}),
              constant(nil)
            ]),
          settings <- member_of([%{}, %{"mode" => %{"$atom" => "wide"}}, 1]),
          extra <- boolean()
        ) do
      [{"component", component}, {"kind", kind}, {"place", place}, {"settings", settings}]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new()
      |> then(&if(extra, do: Map.put(&1, "tint", 1), else: &1))
    end
  end

  @tag verifies: "surface-forms"
  property "a reader gives every fault by path from the document, from_map and from_json alike" do
    check all(list <- list_of(document_cell(), min_length: 1, max_length: 3)) do
      cells = list |> Enum.with_index(fn cell, i -> {"c#{i}", cell} end) |> Map.new()
      json = JSON.encode!(%{"$version" => 1, "surface" => %{"name" => "ops", "cells" => cells}})

      value = %{
        version: 1,
        surface: %{name: "ops", cells: Map.new(cells, fn {n, c} -> {n, keys(c)} end)}
      }

      for result <- [Surface.from_json(json), Surface.from_map(value)],
          match?({:error, _}, result),
          {:error, faults} = result,
          {path, _reason} <- faults,
          do: assert(hd(path) == :surface, "#{inspect(path)} is not by path from the document")
    end
  end

  # A cell's keys as the value spells them; a tagged kind as its spelling.
  defp keys(cell) do
    Map.new(cell, fn
      {"kind", %{"$atom" => spelled}} -> {:kind, spelled}
      {key, value} -> {String.to_existing_atom(key), value}
    end)
  end

  @tag verifies: "surface-forms"
  test "the gates refuse a newer version, a document past a limit and an unknown key" do
    assert {:error, [{[], {:newer_schema, 2, 1}}]} =
             Surface.from_json(~s({"$version": 2, "surface": {}}))

    assert {:error, [{["other"], :unknown_key}]} =
             Surface.from_json(~s({"$version": 1, "surface": {}, "other": 1}))

    assert {:error, [{[:surface], :required}]} = Surface.from_json(~s({"$version": 1}))

    assert {:error, [{[], {:limit, _, _, _} = _}]} =
             Surface.from_json(
               ~s({"$version": 1, "surface": {"name": "#{String.duplicate("a", 100)}"}}),
               limits: [bytes: 20]
             )

    assert {:error, faults} =
             Surface.from_map(%{surface: %{name: "ops", cells: %{"a" => %{component: "x"}}}})

    assert faults == [{[:surface, :cells, "a", :place], :required}]
  end

  @tag verifies: "surface-terms"
  test "settings hold terms: they validate against the component and round-trip both forms" do
    import Macaw.Layers.Color, only: [sigil_RGB: 2]

    settings = %{
      "fill" => ~RGB"#3b6fa8",
      "accent" => {:ramp, "status", 0.5},
      "since" => ~U[2026-10-28 12:00:00Z],
      "where" => {-122.4, 37.8},
      "agg" => :max
    }

    {:ok, s} =
      Surface.new(
        name: "ops",
        cells: %{"a" => %{component: "test.styled", settings: settings, place: @place}}
      )

    registry = Macaw.Registry.new!([Macaw.Test.StyledPackage])
    assert {:ok, v} = Surface.validate(s, registry, %{})
    assert v.cells["a"].settings["fill"] == ~RGB"#3b6fa8"

    assert Surface.from_map(Surface.to_map(s)) == {:ok, s}
    assert {:ok, json} = Surface.to_json(s)

    assert %{"fill" => %{"$rgb" => "#3b6fa8"}, "where" => %{"$point" => [-122.4, 37.8]}} =
             JSON.decode!(json)["surface"]["cells"]["a"]["settings"]

    # The atom a setting spells reads back only with it in the reader's vocabulary;
    # without it, the fault names the spelling, not the surface's own words.
    assert Surface.from_json(json, vocabulary: %{atoms: [:max]}) == {:ok, s}

    assert Surface.from_json(json) ==
             {:error, [{[:surface, :cells, "a", :settings, "agg"], {:unknown_atom, "max"}}]}

    # A kind outside the kinds: an `$atom` the reader doesn't know is refused by name,
    # a spelling by the cell as an unknown kind; both by path from the document (#215).
    kind = fn k ->
      cell = %{
        "component" => "x",
        "kind" => k,
        "place" => %{"x" => 0, "y" => 0, "w" => 1, "h" => 1}
      }

      JSON.encode!(%{"$version" => 1, "surface" => %{"name" => "o", "cells" => %{"a" => cell}}})
    end

    assert Surface.from_json(kind.(%{"$atom" => "nope"})) ==
             {:error, [{[:surface, :cells, "a", :kind], {:unknown_atom, "nope"}}]}

    assert Surface.from_json(kind.("nope")) ==
             {:error, [{[:surface, :cells, "a", :kind], {:unknown_kind, "nope"}}]}

    # A setting of the wrong type, and one the component doesn't declare, at validation.
    # A color setting is a `:term` one, the component's own to judge (#481): CSS text in
    # it is no fault of the surface's.
    {:ok, bad} =
      Surface.new(
        name: "ops",
        cells: %{
          "a" => %{
            component: "test.styled",
            settings: %{"fill" => "#3b6fa8", "since" => "today", "size" => 2},
            place: @place
          }
        }
      )

    assert {:error, faults} = Surface.validate(bad, registry, %{})

    assert faults == [
             {[:cells, "a", :settings, "since"], {:type, :time}},
             {[:cells, "a", :settings, "size"], :unknown_param}
           ]
  end

  @tag verifies: "surface-terms"
  test "the map form is the value; only the JSON adapter refuses what JSON can't hold" do
    settings = %{"extra" => {:a, 1, 2}, "nested" => %{deep: 1}}

    {:ok, s} =
      Surface.new(
        name: "ops",
        cells: %{"a" => %{component: "test.styled", settings: settings, place: @place}}
      )

    assert Surface.from_map(Surface.to_map(s)) == {:ok, s}

    assert Surface.to_json(s) ==
             {:error,
              [
                {[:surface, :cells, "a", :settings, "extra"], {:type, :term}},
                {[:surface, :cells, "a", :settings, "nested", :deep], {:type, :name}}
              ]}
  end

  @tag verifies: "surface-fragment"
  test "stacking a layer adds and replaces cells by name and overrides the title" do
    lower = Surface.fragment(surface())

    higher = %{
      surface: %{
        title: "Overridden",
        cells: %{
          "latency" => %{component: "other", place: @place},
          "extra" => %{component: "x", place: %{@place | y: 2}}
        }
      }
    }

    stacked = Fragment.stack(Surface, [lower, higher])
    assert {:ok, s} = Surface.from_map(Map.put(stacked, :version, 1))
    assert s.title == "Overridden"
    assert Map.keys(s.cells) |> Enum.sort() == ["extra", "latency", "title"]
    assert s.cells["latency"].component == "other"
    assert s.cells["latency"].settings == %{}
  end
end
