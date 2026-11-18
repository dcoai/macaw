defmodule Macaw.StateDefaultsTest do
  # A component's default actions as per-cell state (spec/03 §1.3, #263): a table sorts
  # with no declarations, and Surface.expand/2 writes the wiring out.
  use ExUnit.Case, async: true

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.State.Source
  alias Macaw.Test.Rows

  @now ~U[2026-11-11 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage])

  defp sources,
    do: %{
      "services" => {%Rows{name: "services"}, nil},
      "hosts" => {%Rows{name: "hosts"}, nil}
    }

  defp validate(surface), do: Surface.validate(surface, @registry, sources())

  defp validated(surface) do
    {:ok, v} = validate(surface)
    v
  end

  defp sort(state, instance, column, order) do
    {:ok, event} =
      Event.new(
        name: "sort",
        instance: instance,
        initiator: :visitor,
        time: @now,
        value: %{"sort" => column, "order" => order}
      )

    State.apply(state, event)
  end

  @tag verifies: "state-defaults"
  test "a one-line table takes its default actions as per-cell state, bound and set" do
    v = validated(Surface.build!("status", cells: [{"macaw.table", source: "services"}]))
    cell = v.cells["table_services"]

    assert v.state == %{
             "table_services.sort" => %Source{type: :text, initial: ""},
             "table_services.order" => %Source{
               type: :category,
               values: ["asc", "desc"],
               initial: "asc"
             },
             "table_services.first" => %Source{type: :number, initial: 0}
           }

    assert cell.bound == %{
             "sort" => "table_services.sort",
             "order" => "table_services.order",
             "first" => "table_services.first"
           }

    assert cell.actions == [
             %{on: "sort", set: "table_services.sort", value: {:event, [:value, "sort"]}},
             %{on: "sort", set: "table_services.order", value: {:event, [:value, "order"]}},
             %{on: "range", set: "table_services.first", value: {:event, [:value, "first"]}}
           ]

    # It sorts through apply/2 in both directions, and a third click follows the same rule.
    {:ok, s} = State.new(v)
    {:ok, s, changed} = sort(s, "status-table_services", "v", "asc")
    assert changed == ["table_services.sort"]
    assert State.get(s, "table_services.sort") == {:ok, "v"}
    {:ok, s, ["table_services.order"]} = sort(s, "status-table_services", "v", "desc")
    assert State.get(s, "table_services.order") == {:ok, "desc"}
    {:ok, s, ["table_services.order"]} = sort(s, "status-table_services", "v", "asc")
    assert State.get(s, "table_services.order") == {:ok, "asc"}

    # A value outside the parameter's is refused, the state unchanged.
    assert sort(s, "status-table_services", "v", "up") ==
             {:error, [{[:state, "table_services.order"], {:not_allowed, "up"}}]}

    # It reads like any declared state: a change makes the cell stale.
    assert State.affected(s, ["table_services.sort"]) ==
             %{fetch: [{"table_services", "rows"}], render: ["table_services"]}
  end

  @tag verifies: "state-defaults"
  test "a literal setting is the initial value; a binding, an own action and actions: [] override" do
    literal =
      validated(
        Surface.build!("status",
          cells: [{"macaw.table", source: "services", settings: %{"sort" => "v"}}]
        )
      )

    assert literal.state["table_services.sort"].initial == "v"
    assert {:ok, s} = State.new(literal)
    assert State.get(s, "table_services.sort") == {:ok, "v"}

    # The cell's own binding of sort: no per-cell sort, the order's default still applies.
    bound =
      validated(
        Surface.build!("status",
          state: %{"by" => %{type: :text}},
          cells: [{"macaw.table", source: "services", settings: %{"sort" => {:state, "by"}}}]
        )
      )

    assert Map.keys(bound.state) == ["by", "table_services.first", "table_services.order"]

    assert bound.cells["table_services"].bound == %{
             "sort" => "by",
             "order" => "table_services.order",
             "first" => "table_services.first"
           }

    assert [%{set: "table_services.order"}, %{set: "table_services.first"}] =
             bound.cells["table_services"].actions

    # Its own action on sort: no default on sort applies.
    own = %{on: "sort", set: "by", value: {:event, [:value, "sort"]}}

    acted =
      validated(
        Surface.build!("status",
          state: %{"by" => %{type: :text}},
          cells: [{"macaw.table", source: "services", actions: [own]}]
        )
      )

    # The default on range, an event it has no action on, still applies.
    range = %{on: "range", set: "table_services.first", value: {:event, [:value, "first"]}}
    assert Map.keys(acted.state) == ["by", "table_services.first"]
    assert acted.cells["table_services"].bound == %{"first" => "table_services.first"}
    assert acted.cells["table_services"].actions == [own, range]

    # actions: [] turns them off.
    off =
      validated(
        Surface.build!("status", cells: [{"macaw.table", source: "services", actions: []}])
      )

    assert off.state == %{}
    assert off.cells["table_services"].actions == []

    # A component with no default actions is unchanged.
    brush = validated(Surface.build!("status", cells: [{"test.brush", []}]))
    assert brush.state == %{}
    assert brush.cells["brush"].bound == %{} and brush.cells["brush"].actions == []
  end

  @tag verifies: "state-defaults"
  test "a numbered derived name with per-cell state is refused; named or off, it is fine" do
    two = [{"macaw.table", source: "services"}, {"macaw.table", source: "services"}]

    assert validate(Surface.build!("status", cells: two)) ==
             {:error, [{[:cells, "table_services_2"], {:name_required, :implicit_state}}]}

    # Written by hand under that name, it is refused the same: the document is the same.
    assert {:error, [{[:cells, "table_services_2"], {:name_required, :implicit_state}}]} =
             validate(
               Surface.build!("status",
                 cells: [{"macaw.table", name: "table_services_2", source: "services"}]
               )
             )

    named = [
      {"macaw.table", name: "eu", source: "services"},
      {"macaw.table", name: "us", source: "services"}
    ]

    assert {:ok, _v} = validate(Surface.build!("status", cells: named))

    off = Enum.map(two, fn {c, opts} -> {c, Keyword.put(opts, :actions, [])} end)
    assert {:ok, _v} = validate(Surface.build!("status", cells: off))
  end

  @tag verifies: "state-defaults"
  test "two tables over two sources sort independently, and reordering them moves nothing" do
    cells = [{"macaw.table", source: "services"}, {"macaw.table", source: "hosts"}]
    v = validated(Surface.build!("status", cells: cells))
    reordered = validated(Surface.build!("status", cells: Enum.reverse(cells)))
    assert reordered.state == v.state and reordered.cells == v.cells

    {:ok, s} = State.new(v)
    {:ok, s, ["table_services.sort"]} = sort(s, "status-table_services", "v", "asc")
    assert State.get(s, "table_services.sort") == {:ok, "v"}
    assert State.get(s, "table_hosts.sort") == {:ok, ""}
  end

  @tag verifies: "state-expand"
  test "expand/2 writes the defaults out, validating to the same cells and state" do
    short = Surface.build!("status", cells: [{"macaw.table", source: "services"}])
    expanded = Surface.expand(short, @registry)

    by_hand =
      Surface.build!("status",
        state: %{
          "table_services.sort" => %{type: :text, initial: ""},
          "table_services.order" => %{type: :category, values: ["asc", "desc"], initial: "asc"},
          "table_services.first" => %{type: :number, initial: 0}
        },
        cells: [
          {"macaw.table",
           source: "services",
           settings: %{
             "sort" => {:state, "table_services.sort"},
             "order" => {:state, "table_services.order"},
             "first" => {:state, "table_services.first"}
           },
           actions: [
             %{on: "sort", set: "table_services.sort", value: {:event, [:value, "sort"]}},
             %{on: "sort", set: "table_services.order", value: {:event, [:value, "order"]}},
             %{on: "range", set: "table_services.first", value: {:event, [:value, "first"]}}
           ]}
        ]
      )

    assert expanded == by_hand
    assert Surface.expand(expanded, @registry) == expanded

    v_short = validated(short)
    v_expanded = validated(expanded)
    assert v_short.cells == v_expanded.cells and v_short.state == v_expanded.state

    # The expanded form round-trips through the map and JSON forms.
    assert Surface.from_map(Surface.to_map(expanded)) == {:ok, expanded}
    {:ok, json} = Surface.to_json(expanded)
    assert Surface.from_json(json) == {:ok, expanded}

    # A cell whose component the registry lacks is left as written.
    unknown = Surface.build!("status", cells: [{"nope.table", source: "services"}])
    assert Surface.expand(unknown, @registry) == unknown
  end

  @tag verifies: "state-expand"
  test "actions: [] round-trips; a cell-qualified state name must name a cell" do
    off = Surface.build!("status", cells: [{"macaw.table", source: "services", actions: []}])
    assert Surface.to_map(off).surface.cells["table_services"].actions == []
    assert Surface.from_map(Surface.to_map(off)) == {:ok, off}
    {:ok, json} = Surface.to_json(off)
    assert Surface.from_json(json) == {:ok, off}

    # With no actions key, none is written: the document is as it always was.
    short = Surface.build!("status", cells: [{"macaw.table", source: "services"}])
    refute Map.has_key?(Surface.to_map(short).surface.cells["table_services"], :actions)

    assert Surface.build("status",
             state: %{"nope.sort" => %{type: :text}, "a.b.c" => %{type: :text}},
             cells: [{"macaw.table", source: "services"}]
           ) ==
             {:error,
              [
                {[:state, "a.b.c"], {:type, :name}},
                {[:state, "nope.sort"], {:unknown_cell, "nope"}}
              ]}
  end
end
