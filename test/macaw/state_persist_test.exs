defmodule Macaw.StatePersistTest do
  # A surface's state through a host's persistence (spec/03 §3, #264): written as text,
  # restored value by value as untrusted input.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Layers.Color
  alias Macaw.State.Persistence.{None, Url}
  alias Macaw.Test.Rows

  @registry Registry.new!([Macaw.Builtin, Macaw.Test.StatePackage])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}

  @declared %{
    "level" => %{type: :number},
    "ratio" => %{type: :number},
    "at" => %{type: :time},
    "where" => %{type: :point},
    "tint" => %{type: :color},
    "note" => %{type: :text},
    "agg" => %{type: :category, values: ["max", "mean"], initial: "mean"},
    "search" => %{type: :text, persist: false}
  }

  defp state(opts \\ []) do
    surface =
      Surface.build!("status",
        state: Keyword.get(opts, :state, @declared),
        cells: [
          {"macaw.table",
           source: "services", settings: %{"identity" => "t"}, params: %{"agg" => {:state, "agg"}}},
          {"test.brush", []}
        ]
      )

    sources = %{"services" => {%Rows{params: @params}, nil}}
    {:ok, validated} = Surface.validate(surface, @registry, sources)
    {:ok, state} = State.new(validated)
    state
  end

  defp put(state, values), do: %{state | values: Map.merge(state.values, values)}

  @tag verifies: "state-persist-url"
  test "every type round-trips through the URL's params, and only what changed is written" do
    s = state()
    assert State.persist(s, Url, %{"page" => "2"}) == %{"page" => "2"}

    changed =
      put(s, %{
        "level" => 3,
        "ratio" => 0.25,
        "at" => ~U[2026-11-11 10:00:00.250Z],
        "where" => {-122.5, 37.75},
        "tint" => Color.parse!("#3b6fa8"),
        "note" => "a & b = c",
        "agg" => "max",
        "selection" => %{"t" => ~U[2026-11-11 09:00:00.000000Z]},
        "window" => %{from: ~U[2026-11-11 08:00:00Z], to: ~U[2026-11-11 09:00:00Z]}
      })
      |> put(%{"table_services.sort" => "v", "table_services.order" => "desc"})

    params = State.persist(changed, Url, %{"page" => "2"})
    assert params["page"] == "2"

    assert params["status"] == %{
             "level" => "3",
             "ratio" => "0.25",
             "at" => "2026-11-11T10:00:00.250Z",
             "where" => "-122.5,37.75",
             "tint" => "#3b6fa8",
             "note" => "a & b = c",
             "agg" => "max",
             "selection" => %{"t" => "2026-11-11T09:00:00.000000Z"},
             "window" => %{"from" => "2026-11-11T08:00:00Z", "to" => "2026-11-11T09:00:00Z"},
             "table_services.order" => "desc",
             "table_services.sort" => "v"
           }

    # Restored into a fresh state: every value back as the term it was, a time's precision
    # included, and nothing dropped.
    assert {:ok, restored, []} = State.restore(s, Url, params)
    assert restored.values == changed.values

    # A theme color has no text form (the wire refuses it too): it isn't written, and a
    # reload starts it over.
    themed = put(s, %{"tint" => {:color, "accent"}, "note" => "x"})
    assert State.persist(themed, Url, %{})["status"] == %{"note" => "x"}

    # A last-window and a scalar number read back too.
    last = put(s, %{"window" => %{last: 300}})

    assert {:ok, %{values: %{"window" => %{last: 300}}}, []} =
             State.restore(s, Url, State.persist(last, Url, %{}))
  end

  @tag verifies: "state-persist-url"
  test "persist: false keeps a source out; with no persistence nothing is written" do
    s = put(state(), %{"search" => "my secret", "note" => "shared"})
    assert State.persist(s, Url, %{})["status"] == %{"note" => "shared"}
    assert State.persist(s, None, %{"page" => "2"}) == %{"page" => "2"}
    assert State.restore(s, None, %{"status" => %{"note" => "x"}}) == {:ok, s, []}

    # A source declared persist: false given in the URL is dropped, never restored.
    assert {:ok, r, [{[:state, "search"], :not_persisted}]} =
             State.restore(state(), Url, %{"status" => %{"search" => "x"}})

    assert State.get(r, "search") == {:ok, nil}

    # The key round-trips through the surface's forms, written only when false.
    {:ok, surface} =
      Surface.new(
        name: "s",
        cells: %{"b" => %{component: "test.brush", place: %{x: 0, y: 0, w: 1, h: 1}}},
        state: %{"q" => %{type: :text, persist: false}, "n" => %{type: :number}}
      )

    assert Surface.to_map(surface).surface.state == %{
             "q" => %{type: :text, persist: false},
             "n" => %{type: :number}
           }

    {:ok, json} = Surface.to_json(surface)
    assert Surface.from_json(json) == {:ok, surface}

    assert {:error, [{[:state, "q", :persist], {:type, :boolean}}]} =
             Surface.new(
               name: "s",
               cells: %{"b" => %{component: "test.brush", place: %{x: 0, y: 0, w: 1, h: 1}}},
               state: %{"q" => %{type: :text, persist: "no"}}
             )
  end

  @tag verifies: "state-persist-restore"
  test "a value that can't be used is dropped by path, the rest restored" do
    params = %{
      "status" => %{
        "level" => "three",
        "agg" => "sum",
        "nope" => "1",
        "at" => "yesterday",
        "where" => "1,2,3",
        "tint" => "not a color",
        "note" => "kept",
        "selection" => %{"t" => "noon"},
        "window" => %{"last" => "300", "until" => "now"},
        "table_services.order" => "up"
      }
    }

    assert {:ok, r, dropped} = State.restore(state(), Url, params)
    assert State.get(r, "note") == {:ok, "kept"}

    assert Enum.sort(dropped) == [
             {[:state, "agg"], {:not_allowed, "sum"}},
             {[:state, "at"], {:type, :time}},
             {[:state, "level"], {:type, :number}},
             {[:state, "nope"], {:unknown_state, "nope"}},
             {[:state, "selection"], {:type, :identity}},
             {[:state, "table_services.order"], {:not_allowed, "up"}},
             {[:state, "tint"], {:type, :color}},
             {[:state, "where"], {:type, :point}},
             {[:state, "window"], {:type, :window}}
           ]

    # Everything dropped is at its initial value.
    for {[:state, name], _reason} <- dropped,
        Map.has_key?(r.values, name),
        do: assert(State.get(r, name) == {:ok, r.initial[name]})

    # A window that parses but isn't one (from after to) is judged as apply/2 judges it.
    assert {:ok, _r, [{[:state, "window"], {:type, :window}}]} =
             State.restore(state(), Url, %{
               "status" => %{
                 "window" => %{"from" => "2026-11-11T10:00:00Z", "to" => "2026-11-11T09:00:00Z"}
               }
             })

    # A value a bound request param refuses: dropped at the param's path.
    bound = state(state: Map.put(@declared, "agg", %{type: :category, initial: "mean"}))

    assert {:ok, _r, [{[:cells, "table_services", :params, "agg"], {:enum, ["max", "mean"]}}]} =
             State.restore(bound, Url, %{"status" => %{"agg" => "sum"}})

    # What loads that isn't a map restores nothing.
    s = state()
    assert State.restore(s, Url, %{"status" => "junk"}) == {:ok, s, [{[:state], {:type, :map}}]}
    assert State.restore(s, Url, "junk") == {:ok, s, []}
  end

  @tag verifies: "state-persist-restore"
  property "restoring generated params never raises, and keeps only legal values" do
    s = state()
    names = Map.keys(s.values) ++ ["nope", ""]

    text =
      one_of([
        string(:printable, max_length: 12),
        constant("3"),
        constant("2026-11-11T10:00:00Z"),
        constant("max")
      ])

    value =
      one_of([
        text,
        map(
          list_of(tuple({one_of([text, constant("last"), constant("t")]), text}), max_length: 3),
          &Map.new/1
        ),
        integer(),
        constant(nil)
      ])

    check all(
            given <- map(list_of(tuple({member_of(names), value}), max_length: 8), &Map.new/1),
            wrap <- member_of([:map, :list, :scalar])
          ) do
      carrier =
        case wrap do
          :map -> %{"status" => given}
          :list -> %{"status" => Map.to_list(given)}
          :scalar -> %{"status" => 7}
        end

      assert {:ok, r, dropped} = State.restore(s, Url, carrier)
      assert is_list(dropped)

      # Every restored value is one apply/2 would accept.
      for {name, value} <- r.values, value != s.values[name] do
        assert Macaw.State.Apply.judge(s, name, value) == {:ok, value}
      end
    end
  end
end
