defmodule Macaw.StateTest do
  # Macaw.State, the value, and rendering at it (spec/03 §1.2, §1.4, §1.5; spec/06 §3.5–§3.7).
  use ExUnit.Case, async: true

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Data.Delivery
  alias Macaw.Data.Schema
  alias Macaw.Test.Rows

  @now ~U[2026-11-10 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.SurfacePackage, Macaw.Test.StatePackage])
  @params %{"agg" => %{type: :category, values: ["max", "mean"], default: "mean"}}
  @rows for i <- 0..5, do: %{"t" => @now, "v" => rem(i * 5, 6) * 1.0, "host" => "h#{i}"}

  defp sources(opts \\ []) do
    rows = %Rows{
      rows: @rows,
      params: @params,
      notify: self(),
      name: "services",
      supports: Keyword.get(opts, :supports, [:budget])
    }

    %{"services" => {rows, nil}}
  end

  defp surface(attrs) do
    cells = Keyword.fetch!(attrs, :cells)
    order = cells |> Map.keys() |> Enum.sort()
    Surface.new(Keyword.merge([name: "status", layout: {:stack, order: order}], attrs))
  end

  defp validated(attrs, sources \\ sources()) do
    {:ok, s} = surface(attrs)
    {:ok, v} = Surface.validate(s, @registry, sources)
    v
  end

  defp env(extra \\ []),
    do: Keyword.merge([sources: sources(), registry: @registry, now: @now, ceiling: 1_000], extra)

  defp html({:ok, safe}), do: Phoenix.HTML.safe_to_string(safe)
  defp hosts(html), do: Regex.scan(~r/>(h\d)</, html, capture: :all_but_first) |> List.flatten()

  defp flush do
    receive do
      {:fetched, _, _, _} -> flush()
      {:ordered, _, _} -> flush()
      {:request, _, _} -> flush()
    after
      0 -> :ok
    end
  end

  @tag verifies: "state-new"
  test "new/2 builds every source at its initial value; every bad initial is a fault at once" do
    state = %{
      "sort" => %{type: :text, initial: "v"},
      "region" => %{type: :category, values: ["eu", "us"], initial: {:host, "region"}},
      "level" => %{type: :number},
      "agg" => %{type: :category, values: ["max", "mean", "sum"], initial: {:host, "agg"}}
    }

    cells = %{
      "t" => %{
        component: "macaw.table",
        source: "services",
        params: %{"agg" => {:state, "agg"}},
        settings: %{"sort" => {:state, "sort"}}
      },
      "s" => %{
        component: "macaw.table",
        slots: %{"rows" => %{source: "services", params: %{"agg" => {:state, "agg"}}}}
      }
    }

    v = validated(state: state, cells: cells)

    assert {:ok, s} = State.new(v, host: %{"region" => :eu, agg: "max"})

    # Each table's default actions give it per-cell state for what it doesn't bind (spec/03
    # §1.3): t binds sort, so only its order; s binds neither.
    assert State.values(s) == %{
             "sort" => "v",
             "region" => "eu",
             "level" => nil,
             "agg" => "max",
             "selection" => nil,
             "window" => nil,
             "theme" => nil,
             "zone" => "Etc/UTC",
             "units" => :as_posted,
             "shortcuts" => %{},
             "t.order" => "asc",
             "t.first" => 0,
             "s.sort" => "",
             "s.order" => "asc",
             "s.first" => 0
           }

    assert State.get(s, "region") == {:ok, "eu"}
    assert State.get(s, "nope") == :error

    # Equal inputs give equal states; the state holds no process, reference or time.
    assert State.new(v, host: %{"region" => "eu", "agg" => "max"}) == {:ok, s}
    refute inspect(s) =~ ~r/#PID|#Reference|DateTime/
    assert Process.info(self(), :links) == {:links, []}

    # A missing host key, a value of the wrong type or outside the values, and an initial
    # a bound request param refuses: every fault at once, the shorthand's at its cell's keys.
    assert State.new(v) ==
             {:error,
              [
                {[:state, "agg", :initial], {:missing_host, "agg"}},
                {[:state, "region", :initial], {:missing_host, "region"}}
              ]}

    assert State.new(v, host: %{"region" => true, "agg" => "sum"}) ==
             {:error,
              [
                {[:cells, "s", :slots, "rows", :params, "agg"], {:enum, ["max", "mean"]}},
                {[:cells, "t", :params, "agg"], {:enum, ["max", "mean"]}},
                {[:state, "region", :initial], {:type, :category}}
              ]}

    assert State.new(v, host: %{"region" => "asia", "agg" => "max"}) ==
             {:error, [{[:state, "region", :initial], {:not_allowed, "asia"}}]}

    # Opts that aren't a keyword list, an unknown opt, a host that isn't a map.
    assert State.new(v, :host) == {:error, [{[], {:type, :keyword}}]}
    assert State.new(v, [1]) == {:error, [{[], {:type, :keyword}}]}

    assert {:error, faults} = State.new(v, host: [region: "eu"], ttl: 5)
    assert {[:host], {:type, :map}} in faults
    assert {[:ttl], :unknown_key} in faults
  end

  @tag verifies: ["state-render", "pages-surface-show"]
  test "with no state the initial values render, as show/2 given new/2's state renders them" do
    state = %{
      "sort" => %{type: :text, initial: "v"},
      "order" => %{type: :category, values: ["asc", "desc"], initial: "asc"}
    }

    settings = %{"sort" => {:state, "sort"}, "order" => {:state, "order"}}

    {:ok, s} =
      surface(
        state: state,
        cells: %{"t" => %{component: "macaw.table", source: "services", settings: settings}}
      )

    initial = html(Surface.show(s, env()))
    assert hosts(initial) == ~w(h0 h5 h4 h3 h2 h1)

    {:ok, v} = Surface.validate(s, @registry, sources())
    {:ok, st} = State.new(v)
    assert html(Surface.show(s, env(state: st))) == initial

    # The same surface with the settings written in renders the same.
    {:ok, literal} =
      surface(
        cells: %{
          "t" => %{
            component: "macaw.table",
            source: "services",
            settings: %{"sort" => "v", "order" => "asc"}
          }
        }
      )

    assert html(Surface.show(literal, env())) == initial

    # Given a state, the pure table renders at its values.
    desc = %{st | values: %{st.values | "order" => "desc"}}
    assert hosts(html(Surface.show(s, env(state: desc)))) == ~w(h1 h2 h3 h4 h5 h0)

    # A state of another surface, or no state at all.
    {:ok, other} =
      surface(name: "other", state: state, cells: %{"t" => %{component: "test.dial"}})

    {:ok, ov} = Surface.validate(other, @registry, sources())
    {:ok, ost} = State.new(ov)

    assert Surface.show(s, env(state: ost)) ==
             {:error, [{[:state], {:surface_mismatch, "other"}}]}

    assert Surface.show(s, env(state: %{})) == {:error, [{[:state], {:type, :state}}]}

    # A surface with no state renders the same with or without new/2's state.
    {:ok, plain} = surface(cells: %{"t" => %{component: "macaw.table", source: "services"}})
    {:ok, pv} = Surface.validate(plain, @registry, sources())
    {:ok, pst} = State.new(pv)
    assert html(Surface.show(plain, env(state: pst))) == html(Surface.show(plain, env()))
  end

  @tag verifies: ["state-render", "pages-surface-render"]
  test "a contained cell receives its bound setting through bound/3; a state slot is delivered from it" do
    state = %{"level" => %{type: :number, initial: 3}, "pick" => %{type: :number}}

    {:ok, s} =
      surface(
        state: state,
        cells: %{
          "d" => %{component: "test.dial", settings: %{"level" => {:state, "level"}}},
          "c" => %{component: "test.counter", slots: %{"rows" => %{source: {:state, "pick"}}}}
        }
      )

    {:ok, v} = Surface.validate(s, @registry, sources())
    {:ok, st} = State.new(v)

    initial = html(Surface.show(s, env()))
    assert initial =~ "level 3, received [3]"
    assert initial =~ "No data"

    picked = %{st | values: %{st.values | "level" => 8, "pick" => 2}}
    html = html(Surface.show(s, env(state: picked)))
    assert html =~ "level 8, received [8]"
    assert html =~ "<p>1 rows</p>"

    fetched = Surface.fetch(v, sources: sources(), now: @now, ceiling: 1_000, state: picked)
    assert Delivery.rows!(fetched["c"].deliveries["rows"]) == [%{"pick" => 2}]
    refute_received {:fetched, _, _, _}

    # A state given to fetch/2 of another kind draws every slot invalid; render/3 has no
    # fault to answer, so to it the same state is a wrong call.
    assert Surface.fetch(v, sources: sources(), now: @now, ceiling: 1_000, state: :nope)["c"].drawn ==
             :invalid

    assert_raise MatchError, fn ->
      Surface.render(v, fetched, sources: sources(), now: @now, ceiling: 1_000, state: :nope)
    end
  end

  @tag verifies: ["state-render", "pages-surface-fetch"]
  test "a bound request param is resolved before pooling, so slots pool on the params sent" do
    state = %{"agg" => %{type: :category, values: ["max", "mean"], initial: "max"}}

    cells = %{
      "a" => %{component: "macaw.table", source: "services", params: %{"agg" => {:state, "agg"}}},
      "b" => %{component: "macaw.table", source: "services", params: %{"agg" => "max"}}
    }

    v = validated(state: state, cells: cells)
    {:ok, st} = State.new(v)

    Surface.fetch(v, sources: sources(), now: @now, ceiling: 1_000)
    assert_received {:fetched, "services", _, %{"agg" => "max"}}
    refute_received {:fetched, _, _, _}

    mean = %{st | values: %{st.values | "agg" => "mean"}}
    Surface.fetch(v, sources: sources(), now: @now, ceiling: 1_000, state: mean)
    assert_received {:fetched, "services", _, %{"agg" => "max"}}
    assert_received {:fetched, "services", _, %{"agg" => "mean"}}
    flush()

    # A value the source's declared param refuses draws its cell invalid, never fetched.
    bad = %{st | values: %{st.values | "agg" => "sum"}}
    fetched = Surface.fetch(v, sources: sources(), now: @now, ceiling: 1_000, state: bad)
    assert fetched["a"].drawn == :invalid
    assert fetched["b"].drawn == :live
  end

  @tag verifies: ["state-window-time", "pages-surface-fetch"]
  test "the window reaches only slots whose source has a :time window field" do
    plain = Schema.new!(%{"v" => %{type: :number}, "host" => %{type: :category, identity: true}})

    sources = %{
      "ts" =>
        {%Rows{rows: @rows, requests: self(), name: "ts", supports: [:budget, :as_of]}, nil},
      "plain" =>
        {%Rows{
           rows: [%{"v" => 1.0, "host" => "a"}],
           schema: plain,
           requests: self(),
           name: "plain"
         }, nil}
    }

    v =
      validated(
        [
          cells: %{
            "s" => %{component: "test.series", source: "ts", fields: %{"y" => "v"}},
            "p" => %{component: "macaw.table", source: "plain"}
          }
        ],
        sources
      )

    {:ok, st} = State.new(v)

    fetch = fn state ->
      Surface.fetch(v, sources: sources, now: @now, ceiling: 1_000, state: state)
    end

    window = fn w ->
      fetch.(%{st | values: %{st.values | "window" => w}})
      assert_received {:request, "ts", ts}
      assert_received {:request, "plain", p}
      assert {p.window, p.as_of} == {nil, nil}
      {ts.window, ts.as_of}
    end

    assert window.(nil) == {nil, nil}
    assert window.(%{last: 60}) == {[~U[2026-11-10 11:59:00.000Z], @now], nil}

    from = ~U[2026-11-10 10:00:00Z]
    as_of = ~U[2026-11-10 11:00:00Z]
    assert window.(%{from: from, to: @now, as_of: as_of}) == {[from, @now], as_of}

    # A slot without a time window field is delivered the same whatever the window.
    unwindowed = fetch.(st)["p"]
    assert fetch.(%{st | values: %{st.values | "window" => %{last: 60}}})["p"] == unwindowed
  end
end
