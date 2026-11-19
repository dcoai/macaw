defmodule Macaw.ManagerTest do
  # The paths outside a live page read through a source manager's reader when the host
  # gives one (spec/06 §3.5, spec/07 §2.2, #443): fetch/2 once per pooled request, legal/2
  # and check/3 once per {source, field}, each answering what the direct path answers.
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest Macaw.Surface.Reader

  alias Macaw.{Page, State, Surface}
  alias Macaw.Test.{Reader, Rows}

  @now ~U[2026-11-18 12:05:00Z]
  @params %{"p" => %{type: :number, default: 1}}

  defp registry, do: Macaw.Registry.new!([Macaw.Builtin])

  defp rows(hosts),
    do:
      for(
        {host, i} <- Enum.with_index(hosts),
        do: %{"t" => DateTime.add(@now, -i * 60), "v" => i, "host" => host}
      )

  defp sources(hosts),
    do: %{"lat" => {%Rows{rows: rows(hosts), params: @params, notify: self()}, nil}}

  defp manager(sources, opts \\ []),
    do: {Reader, struct(%Reader{sources: sources, notify: self()}, opts)}

  # Received messages of `tag`'s shape, in the order sent.
  defp received(tag, acc \\ []) do
    receive do
      message when elem(message, 0) == tag -> received(tag, [message | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp table(name, y, h, p),
    do:
      {name,
       %{
         component: "macaw.table",
         place: %{x: 0, y: y, w: 6, h: h},
         slots: %{"rows" => %{source: "lat", params: %{"p" => p}}}
       }}

  # Three tables of one source: two asking the same request at different budgets, one
  # asking another param.
  defp surface(sources) do
    {:ok, surface} =
      Surface.new(
        name: "m",
        cells: Map.new([table("a", 0, 1, 1), table("b", 1, 3, 1), table("c", 4, 1, 2)])
      )

    {:ok, validated} = Surface.validate(surface, registry(), sources)
    validated
  end

  # The surface's state with its window at `window`.
  defp windowed(v, window) do
    {:ok, st} = State.new(v)
    %{st | values: Map.put(st.values, "window", window)}
  end

  defp env(sources, more \\ []),
    do: Keyword.merge([sources: sources, now: @now, ceiling: 500], more)

  describe "fetch/2" do
    @tag verifies: "fetch-manager"
    test "reads each pooled request through the manager once and fetches nothing" do
      sources = sources(["api", "web", "db"])
      v = surface(sources)
      hour = windowed(v, %{last: 3600})
      direct = Surface.fetch(v, env(sources, state: hour))
      assert length(received(:fetched)) == 2

      through = Surface.fetch(v, env(sources, state: hour, manager: manager(sources)))
      windows = received(:window)

      # The two equal requests pool at the larger budget: two windows for three cells,
      # each carrying the surface's window. The reader's own reads are the only fetches.
      assert [{:window, "lat", r1}, {:window, "lat", r2}] = Enum.sort(windows)
      assert Enum.sort([r1.params, r2.params]) == [%{"p" => 1}, %{"p" => 2}]
      assert Enum.all?([r1, r2], &(&1.window != nil))
      assert length(received(:fetched)) == 2
      assert through == direct
      assert Enum.all?(Map.values(through), &(&1.drawn == :live))

      # A pulse whose window moved reads each pool again, once.
      st = windowed(v, %{last: 600})
      Surface.fetch(v, env(sources, manager: manager(sources), state: st))
      assert length(received(:window)) == 2
      received(:fetched)
    end

    @tag verifies: "fetch-manager"
    test "a window not held draws loading, an error down, and a bad manager every cell invalid" do
      sources = sources(["api"])
      v = surface(sources)

      loading = Surface.fetch(v, env(sources, manager: manager(sources, window: :loading)))
      assert Enum.all?(Map.values(loading), &(&1 == %{deliveries: %{}, drawn: :loading}))

      down = Surface.fetch(v, env(sources, manager: manager(sources, window: {:error, :gone})))
      assert Enum.all?(Map.values(down), &(&1.drawn == :down))

      odd = Surface.fetch(v, env(sources, manager: manager(sources, window: :what)))
      assert Enum.all?(Map.values(odd), &(&1.drawn == :down))
      received(:window)

      for bad <- [Reader, {String, nil}, {:no_such_module, nil}, "reader"] do
        refused = Surface.fetch(v, env(sources, manager: bad))
        assert Enum.all?(Map.values(refused), &(&1.drawn == :invalid))

        assert Surface.readers(v, env(sources, manager: bad)) ==
                 {:error, [{[:manager], {:type, :reader}}]}
      end

      assert received(:window) == [] and received(:fetched) == []

      # `nil` is no manager: the sources are fetched.
      assert Surface.fetch(v, env(sources, manager: nil)) == Surface.fetch(v, env(sources))
      assert length(received(:fetched)) == 4
    end

    @tag verifies: "fetch-manager"
    test "a source missing from sources: is invalid without asking the manager" do
      sources = sources(["api"])
      v = surface(sources)
      fetched = Surface.fetch(v, env(%{}, manager: manager(sources)))
      assert Enum.all?(Map.values(fetched), &(&1.drawn == :invalid))
      assert received(:window) == []
    end
  end

  defp page do
    {:ok, page} =
      Page.new(
        name: "pair",
        path: "/pair/:from/:to",
        title: "P",
        h1: "P",
        template: ["site"],
        params: %{
          "from" => %{type: :category, values_from: "lat.host"},
          "to" => %{type: :category, values_from: "lat.host"}
        }
      )

    page
  end

  defp legal_surface(sources) do
    surface =
      Surface.build!("status",
        state: %{
          "a" => %{type: :category, values_from: "lat.host"},
          "b" => %{type: :category, values_from: "lat.host", multi: true}
        },
        cells: [{"macaw.table", source: "lat", params: %{"p" => 1}}]
      )

    {:ok, validated} = Surface.validate(surface, registry(), sources)
    validated
  end

  describe "check/3 and legal/2" do
    @tag verifies: "values-from-manager"
    test "two params of one field are read once, directly and through the manager" do
      sources = sources(["api", "web"])
      params = %{"from" => "api", "to" => "web"}
      check_env = [sources: sources, now: @now]

      assert Page.check(page(), params, check_env) == {:ok, params}
      assert length(received(:fetched)) == 1

      through = check_env ++ [manager: manager(sources)]
      assert Page.check(page(), params, through) == {:ok, params}
      assert [{:distinct, "lat", "host", request}] = received(:distinct)
      assert request.now == @now and request.viewer == nil

      assert Page.check(page(), %{"from" => "api", "to" => "db"}, through) ==
               {:not_found, [{["to"], {:not_allowed, "db"}}]}

      assert length(received(:distinct)) == 1
      received(:fetched)
    end

    @tag verifies: "values-from-manager"
    test "legal/2 reads each {source, field} through the manager once" do
      sources = sources(["api", "web", "api"])
      v = legal_surface(sources)
      received(:fetched)

      direct = Surface.legal(v, sources: sources, now: @now)

      assert direct ==
               {:ok, %{"a" => MapSet.new(["api", "web"]), "b" => MapSet.new(["api", "web"])}}

      assert length(received(:fetched)) == 1

      assert Surface.legal(v, sources: sources, now: @now, manager: manager(sources)) == direct
      assert length(received(:distinct)) == 1
      received(:fetched)
    end

    @tag verifies: "values-from-manager"
    test "declared values need no read; a reader's error is unavailable; a bad manager a fault" do
      schema =
        Macaw.Data.Schema.new!(%{
          "t" => %{type: :time},
          "v" => %{type: :number},
          "host" => %{type: :category, values: ["api", "web"]}
        })

      declared = %{"lat" => {%Rows{schema: schema, params: @params, notify: self()}, nil}}
      env = [sources: declared, now: @now, manager: manager(declared)]

      assert Page.check(page(), %{"from" => "api", "to" => "web"}, env) ==
               {:ok, %{"from" => "api", "to" => "web"}}

      assert received(:distinct) == [] and received(:fetched) == []

      sources = sources(["api"])

      failing = [
        sources: sources,
        now: @now,
        manager: manager(sources, distinct: {:error, :cold})
      ]

      assert Page.check(page(), %{"from" => "api", "to" => nil}, failing) ==
               {:error, [{["from"], {:unavailable, :cold}}]}

      odd = [sources: sources, now: @now, manager: manager(sources, distinct: [:api])]

      assert Surface.legal(legal_surface(sources), odd) ==
               {:error,
                [
                  {[:state, "a", :values_from], {:unavailable, :answer}},
                  {[:state, "b", :values_from], {:unavailable, :answer}}
                ]}

      for bad <- [Reader, {Enum, nil}, 7] do
        assert Page.check(page(), %{}, sources: sources, now: @now, manager: bad) ==
                 {:error, [{[:manager], {:type, :reader}}]}

        assert Surface.legal(legal_surface(sources), sources: sources, now: @now, manager: bad) ==
                 {:error, [{[:manager], {:type, :reader}}]}
      end

      assert Page.check(page(), %{"from" => "api"}, sources: sources, now: @now, manager: nil) ==
               {:ok, %{"from" => "api"}}

      received(:distinct)
      received(:fetched)
    end

    @tag verifies: "values-from-manager"
    property "check/3 and legal/2 through a manager answer what the direct path answers" do
      hosts = member_of(["api", "web", "db", :cache, nil])

      check all(
              present <- list_of(hosts, max_length: 12),
              from <- hosts,
              to <- hosts,
              max_runs: 100
            ) do
        rows =
          for {host, i} <- Enum.with_index(present),
              do: %{"t" => DateTime.add(@now, -i), "v" => i, "host" => host}

        sources = %{"lat" => {%Rows{rows: rows, params: @params}, nil}}
        direct = [sources: sources, now: @now]
        through = direct ++ [manager: {Reader, %Reader{sources: sources}}]
        params = %{"from" => from, "to" => to}

        assert Page.check(page(), params, through) == Page.check(page(), params, direct)

        v = legal_surface(sources)
        assert Surface.legal(v, through) == Surface.legal(v, direct)
      end
    end
  end
end
