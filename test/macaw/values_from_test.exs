defmodule Macaw.ValuesFromTest do
  # The request-time check (spec/07 §2.2) and several values (spec/03 §1.7): legal values
  # from data, for a page param before render and for a state at each change, and `multi`
  # and `max`.
  use ExUnit.Case, async: true

  alias Macaw.{Page, State, Surface}
  alias Macaw.Data.Event
  alias Macaw.State.Persistence.Url
  alias Macaw.State.Source

  @now ~U[2026-11-18 12:05:00Z]
  @rows [
    %{"t" => ~U[2026-11-18 12:00:00Z], "v" => 1, "host" => "api"},
    %{"t" => ~U[2026-11-18 12:01:00Z], "v" => 2, "host" => "web"},
    %{"t" => ~U[2026-11-18 12:02:00Z], "v" => 3, "host" => "api"}
  ]

  defp sources(opts \\ []),
    do: %{"services" => {struct(%Macaw.Test.Rows{rows: @rows, notify: self()}, opts), nil}}

  defp registry, do: Macaw.Registry.new!([Macaw.Builtin])

  defp page do
    {:ok, page} =
      Page.new(
        name: "service",
        path: "/service/:service",
        title: "S",
        h1: "S",
        template: ["site"],
        params: %{
          "service" => %{type: :category, values_from: "services.host"},
          "tier" => %{type: :category, default: nil, values_from: "tiers.name"}
        }
      )

    page
  end

  # A surface whose table's sort event sets `name`, declared as `entry`.
  defp surface(name, entry, cell \\ []) do
    Surface.build!("status",
      state: %{name => entry},
      cells: [
        {"macaw.table",
         [
           name: "services",
           source: "services",
           actions: [%{on: "sort", set: name, value: {:event, :value}}]
         ] ++ cell}
      ]
    )
  end

  defp validated(name, entry, sources \\ sources()) do
    Surface.validate(surface(name, entry), registry(), sources)
  end

  defp event(value) do
    {:ok, event} =
      Event.new(
        name: "sort",
        instance: "status-services",
        value: value,
        initiator: :visitor,
        time: @now
      )

    event
  end

  defp drain do
    receive do
      {:fetched, _source, _budget, _params} -> drain()
    after
      0 -> :ok
    end
  end

  @tag verifies: "values-from-page"
  test "a page param outside its source's current values is refused before render, one among them passes" do
    page = page()
    env = [sources: sources(), now: @now]

    assert Page.values_from(page) == %{
             "service" => {"services", "host"},
             "tier" => {"tiers", "name"}
           }

    {:ok, params} = Page.params(page, %{"service" => "web"})
    assert Page.check(page, params, env) == {:ok, params}
    assert_received {:fetched, "rows", nil, %{}}

    {:ok, params} = Page.params(page, %{"service" => "db"})
    assert Page.check(page, params, env) == {:not_found, [{["service"], {:not_allowed, "db"}}]}

    # An atom is compared by its spelling, as a category's value is.
    assert {:ok, _params} = Page.check(page, %{"service" => :api, "tier" => nil}, env)

    # A field whose schema declares its values answers them, with no fetch.
    drain()
    schema = Macaw.Data.Schema.new!(%{"host" => %{type: :category, values: ["api", "db"]}})
    declared = [sources: sources(schema: schema), now: @now]
    assert {:ok, _params} = Page.check(page, %{"service" => "db"}, declared)
    refute_received {:fetched, _source, _budget, _params}

    assert Page.check(page, %{"service" => "web"}, declared) ==
             {:not_found, [{["service"], {:not_allowed, "web"}}]}
  end

  @tag verifies: "values-from-page"
  test "a check that can't be made is an error, never a 404, and a bad env is its faults by key" do
    page = page()

    assert Page.check(page, %{"service" => "api", "tier" => "gold"},
             sources: sources(),
             now: @now
           ) ==
             {:error, [{["tier"], {:unknown_source, "tiers"}}]}

    assert Page.check(page, %{"service" => "api"}, sources: sources(mode: :error), now: @now) ==
             {:error, [{["service"], {:unavailable, :down}}]}

    assert Page.check(page, %{"service" => "api"},
             sources: %{"services" => {:not_a_source, nil}},
             now: @now
           ) == {:error, [{["service"], {:bad_source, "services"}}]}

    {:ok, other} =
      Page.new(
        name: "o",
        path: "/o",
        title: "O",
        h1: "O",
        template: ["site"],
        params: %{"x" => %{type: :category, values_from: "services.zone"}}
      )

    assert Page.check(other, %{"x" => "a"}, sources: sources(), now: @now) ==
             {:error, [{["x"], {:unknown_field, "zone"}}]}

    assert Page.check(page, %{}, sources: :none, timeout: -1, shade: 1) ==
             {:error,
              [
                {[:now], :required},
                {[:shade], :unknown_key},
                {[:sources], {:type, :map}},
                {[:timeout], {:type, :non_neg_integer}}
              ]}

    assert Page.check(page, %{}, :none) == {:error, [{[], {:type, :keyword}}]}
  end

  @tag verifies: "values-from-state"
  test "a state's values_from is checked at each change against the values legal/2 reads, refused by path" do
    {:ok, validated} = validated("host", %{type: :category, values_from: "services.host"})
    assert validated.state["host"].values_from == "services.host"

    assert {:ok, legal} = Surface.legal(validated, sources: sources(), now: @now)
    assert legal == %{"host" => MapSet.new(["api", "web"])}
    {:ok, state} = State.new(validated)

    assert {:ok, next, ["host"]} = State.apply(state, event("web"), legal: legal)
    assert State.get(next, "host") == {:ok, "web"}

    assert State.apply(state, event("db"), legal: legal) ==
             {:error, [{[:state, "host"], {:not_allowed, "db"}}]}

    # With no legal values given, a change can't be checked, and isn't applied.
    assert State.apply(state, event("web")) ==
             {:error, [{[:state, "host"], {:unchecked, :values_from}}]}

    # nil clears it, always legal.
    assert {:ok, cleared, ["host"]} = State.apply(next, event(nil))
    assert State.get(cleared, "host") == {:ok, nil}

    assert State.apply(state, event("web"), legal: :all) ==
             {:error, [{[:legal], {:type, :map}}]}

    assert State.apply(state, event("web"), legal: %{"host" => "web"}) ==
             {:error, [{[:legal, "host"], {:type, :list}}]}

    # A list is legal values too, spelled at the check: an atom names its category.
    assert {:ok, _next, ["host"]} = State.apply(state, event("web"), legal: %{"host" => [:web]})

    assert State.apply(state, event("db"), legal: %{"host" => ["api", "web"]}) ==
             {:error, [{[:state, "host"], {:not_allowed, "db"}}]}

    # A source that can't answer now is a fault at the state's values_from.
    assert Surface.legal(validated, sources: sources(mode: :error), now: @now) ==
             {:error, [{[:state, "host", :values_from], {:unavailable, :down}}]}

    assert Surface.legal(validated, now: @now) == {:error, [{[:sources], :required}]}
  end

  @tag verifies: "static-pass-values-from"
  test "a state's values_from is judged at load: its form, its source, its field and its type, and it round-trips" do
    assert Source.new(%{type: :category, values_from: "hosts"}) ==
             {:error, [{[:values_from], {:type, :values_from}}]}

    assert Source.new(%{type: :category, values: ["a"], values_from: "services.host"}) ==
             {:error, [{[:values_from], :values_and_values_from}]}

    assert {:error, faults} = validated("host", %{type: :category, values_from: "nowhere.host"})
    assert {[:state, "host", :values_from], {:unknown_source, "nowhere"}} in faults

    assert {:error, faults} = validated("host", %{type: :category, values_from: "services.zone"})
    assert {[:state, "host", :values_from], {:unknown_field, "zone"}} in faults

    assert {:error, faults} = validated("host", %{type: :text, values_from: "services.host"})
    assert {[:state, "host", :values_from], {:field_type, "host", :category, :text}} in faults

    surface = surface("host", %{type: :category, values_from: "services.host"})
    assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}
    assert {:ok, json} = Surface.to_json(surface)
    assert json =~ ~s("values_from":"services.host")
    assert Surface.from_json(json) == {:ok, surface}
  end

  @tag verifies: "state-multi"
  test "a multi state holds distinct values of its type, at most max, judged value by value" do
    assert {:ok, %Source{multi: true, max: 2, initial: ["a"]}} =
             Source.new(%{type: :category, multi: true, max: 2, initial: [:a]})

    assert Source.new(%{type: :category, multi: :yes, max: 0}) ==
             {:error, [{[:max], {:type, :pos_integer}}, {[:multi], {:type, :boolean}}]}

    assert Source.new(%{type: :category, max: 2}) == {:error, [{[:max], {:requires, :multi}}]}

    assert Source.new(%{type: :number, multi: true, initial: 3}) ==
             {:error, [{[:initial], {:type, {:list, :number}}}]}

    assert Source.new(%{type: :category, multi: true, max: 1, initial: ["a", "b"]}) ==
             {:error, [{[:initial], {:limit, :max, 1, 2}}]}

    assert Source.new(%{type: :category, multi: true, values: ["a"], initial: ["b"]}) ==
             {:error, [{[:initial], {:not_allowed, "b"}}]}

    entry = %{type: :category, values: ["a", "b", "c"], multi: true, max: 2}
    {:ok, validated} = validated("skills", entry)
    {:ok, state} = State.new(validated)

    assert {:ok, next, ["skills"]} = State.apply(state, event(["b", "a"]))
    assert State.get(next, "skills") == {:ok, ["b", "a"]}
    # [] is no value.
    assert {:ok, cleared, ["skills"]} = State.apply(next, event([]))
    assert State.get(cleared, "skills") == {:ok, nil}

    assert State.apply(state, event(["a", "b", "c"])) ==
             {:error, [{[:state, "skills"], {:limit, :max, 2, 3}}]}

    assert State.apply(state, event(["a", "a"])) ==
             {:error, [{[:state, "skills"], {:duplicate, "a"}}]}

    assert State.apply(state, event(["a", "z"])) ==
             {:error, [{[:state, "skills"], {:not_allowed, "z"}}]}

    assert State.apply(state, event("a")) ==
             {:error, [{[:state, "skills"], {:type, {:list, :category}}}]}

    # Each value of a multi state with values from data is checked.
    {:ok, from} =
      validated("hosts", %{type: :category, values_from: "services.host", multi: true})

    {:ok, s} = State.new(from)
    {:ok, legal} = Surface.legal(from, sources: sources(), now: @now)
    assert {:ok, _s, ["hosts"]} = State.apply(s, event(["web", "api"]), legal: legal)

    assert State.apply(s, event(["web", "db"]), legal: legal) ==
             {:error, [{[:state, "hosts"], {:not_allowed, "db"}}]}
  end

  @tag verifies: "state-multi"
  test "a multi state round-trips through the forms, persistence and the wire, and a slot reads one row per value" do
    entry = %{type: :time, multi: true, max: 3}
    surface = surface("marks", entry)
    assert Surface.from_map(Surface.to_map(surface)) == {:ok, surface}
    assert {:ok, json} = Surface.to_json(surface)
    assert json =~ ~s("multi":true) and json =~ ~s("max":3)
    assert Surface.from_json(json) == {:ok, surface}

    {:ok, validated} = Surface.validate(surface, registry(), sources())
    {:ok, fresh} = State.new(validated)

    # The wire reads each value by the state's type.
    payload =
      ~s({"instance":"status-services","name":"sort","value":["2026-11-18T12:00:00Z","2026-11-18T12:01:00+00:00"]})

    assert {:ok, event} = State.event(validated, %{"mw" => payload}, @now)
    assert event.value == [~U[2026-11-18 12:00:00Z], ~U[2026-11-18 12:01:00Z]]

    bad = ~s({"instance":"status-services","name":"sort","value":["soon"]})

    assert State.event(validated, %{"mw" => bad}, @now) ==
             {:error, [{[:value], {:type, {:list, :time}}}]}

    {:ok, state, ["marks"]} = State.apply(fresh, event)

    # Persistence holds the values by position, and reads them back.
    params = State.persist(state, Url, %{})

    assert params["status"]["marks"] == %{
             "0" => "2026-11-18T12:00:00Z",
             "1" => "2026-11-18T12:01:00Z"
           }

    assert {:ok, restored, []} = State.restore(fresh, Url, params)
    assert restored.values == state.values

    assert {:ok, _same, [{[:state, "marks"], {:type, {:list, :time}}}]} =
             State.restore(fresh, Url, %{
               "status" => %{"marks" => %{"1" => "2026-11-18T12:00:00Z"}}
             })

    # A slot bound to it is delivered one row per value, in its order.
    bound =
      Surface.build!("bound",
        state: %{"marks" => entry},
        cells: [{"macaw.table", name: "marks", source: {:state, "marks"}, actions: []}]
      )

    {:ok, v} = Surface.validate(bound, registry(), sources())
    {:ok, s} = State.new(v)

    {:ok, s, _changed} =
      State.put(s, %{"marks" => [~U[2026-11-18 12:00:00Z], ~U[2026-11-18 12:01:00Z]]})
      |> then(fn {:ok, s, c, []} -> {:ok, s, c} end)

    fetched = Surface.fetch(v, now: @now, ceiling: 100, state: s)

    {:ok, rows} =
      Macaw.Data.Table.rows(Macaw.Data.Delivery.table!(fetched["marks"].deliveries["rows"]))

    assert Enum.map(rows, & &1["marks"]) == [~U[2026-11-18 12:00:00Z], ~U[2026-11-18 12:01:00Z]]

    # A parameter holds one value, so a multi state binds no setting and no request param.
    assert {:error, faults} =
             Surface.validate(
               surface("skills", %{type: :category, values: ["asc", "desc"], multi: true},
                 settings: %{"order" => {:state, "skills"}}
               ),
               registry(),
               sources()
             )

    assert {[:cells, "services", :settings, "order"], {:multi_state, "skills"}} in faults

    params_bound =
      Surface.build!("p",
        state: %{"region" => %{type: :category, multi: true}},
        cells: [{"macaw.table", source: "services", params: %{"region" => {:state, "region"}}}]
      )

    assert {:error, faults} =
             Surface.validate(params_bound, registry(), %{
               "services" =>
                 {%Macaw.Test.Rows{params: %{"region" => %{type: :category, default: nil}}}, nil}
             })

    assert {[:cells, "table_services", :params, "region"], {:multi_state, "region"}} in faults
  end
end
