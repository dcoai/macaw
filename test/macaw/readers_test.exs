defmodule Macaw.ReadersTest do
  # A surface's readers and drawn states, the rules fetching is defined over (spec/06 §3.5).
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Component.Drawn
  alias Macaw.Data.Delivery
  alias Macaw.Data.Derived.Output
  alias Macaw.Data.Source.Request
  alias Macaw.Test.Rows

  @now ~U[2026-11-16 12:00:00Z]

  defmodule Reader do
    @moduledoc false
    # Two slots whose budget and order its settings choose: a level of 0 is a bad budget,
    # and a sort naming a role or a field the schema lacks is an order fetching refuses.
    use Macaw.Component, name: "test.reader", kinds: [:content]

    @impl true
    def parameters,
      do: %{
        "level" => %{type: :number, default: 10, bindable: true},
        "sort" => %{type: :text, default: "", bindable: true}
      }

    @impl true
    def declarations(_settings),
      do: {:ok, slots: %{"a" => %{requires: %{"y" => %{type: :number}}}, "b" => %{}}}

    @impl true
    def budget(_slot, %{"level" => level}, {w, _h}) when level > 0, do: max(1, trunc(w / level))
    def budget(_slot, _settings, _size), do: 0

    @impl true
    def order(_slot, %{"sort" => ""}), do: []
    def order(_slot, %{"sort" => "role"}), do: [{{:role, "y"}, :asc}]
    def order(_slot, %{"sort" => field}), do: [{field, :desc}]

    @impl true
    def render(:content, assigns), do: Drawn.render(assigns.drawn, assigns.context)
  end

  defmodule ReaderPackage do
    @moduledoc false
    def __members__, do: [Macaw.ReadersTest.Reader, Macaw.Test.Counter]
  end

  @registry Registry.new!([ReaderPackage])
  @params %{"p" => %{type: :number, default: 1}}
  @state %{
    "p" => %{type: :number, initial: 1},
    "level" => %{type: :number, initial: 10},
    "sort" => %{type: :text, initial: ""},
    "pick" => %{type: :number, initial: 1}
  }

  defp rows(n),
    do:
      for(
        i <- 1..n//1,
        do: %{"t" => DateTime.add(@now, -i * 60), "v" => i * 1.0, "host" => "h#{rem(i, 3)}"}
      )

  defp source(name, opts),
    do: {struct(Rows, [name: name, params: @params, requests: self()] ++ opts), nil}

  # A cell of test.reader at row `y`, its slots bound to the sources named, its settings and
  # params literal or bound to the state.
  defp reader_cell do
    gen all(
          x <- integer(0..6),
          w <- integer(1..6),
          h <- integer(1..3),
          a <- member_of(["lat", "down", "gone", "derived"]),
          b <- member_of(["lat", "down", "gone"]),
          pa <- one_of([constant({:state, "p"}), integer(1..2)]),
          pb <- one_of([constant({:state, "p"}), integer(1..2)]),
          level <- one_of([constant({:state, "level"}), integer(1..20)]),
          sort <- one_of([constant({:state, "sort"}), member_of(["", "v"])])
        ) do
      fn y ->
        %{
          component: "test.reader",
          place: %{x: x, y: y, w: w, h: h},
          settings: %{"level" => level, "sort" => sort},
          slots: %{
            "a" => a_slot(a, pa),
            "b" => %{source: b, params: %{"p" => pb}}
          }
        }
      end
    end
  end

  # A derived source's output declares no params.
  defp a_slot("derived", _p), do: %{source: "derived", fields: %{"y" => "v"}}
  defp a_slot(source, p), do: %{source: source, fields: %{"y" => "v"}, params: %{"p" => p}}

  defp counter_cell do
    constant(fn y ->
      %{
        component: "test.counter",
        place: %{x: 0, y: y, w: 2, h: 1},
        slots: %{"rows" => %{source: {:state, "pick"}}}
      }
    end)
  end

  # A surface of up to four cells, each on rows of its own, with the state's values, the
  # env's sizes and ceiling, and the sources' rows and modes drawn.
  defp case_gen do
    gen all(
          cells <- list_of(one_of([reader_cell(), counter_cell()]), min_length: 1, max_length: 4),
          p <- one_of([integer(1..3), constant("not a number")]),
          level <- one_of([integer(0..30), float(min: 0.5, max: 4.0)]),
          sort <- member_of(["", "v", "t", "role", "nope"]),
          pick <- one_of([constant(nil), integer(0..9)]),
          window <- member_of([nil, %{last: 3600}, %{from: DateTime.add(@now, -600), to: @now}]),
          supports <- member_of([[:budget], [:budget, :order]]),
          n <- integer(0..40),
          mode <- member_of([:ok, :capped]),
          width <- integer(100..30_000),
          row_height <- integer(10..200),
          ceiling <- integer(1..500)
        ) do
      cells = cells |> Enum.with_index() |> Map.new(fn {cell, i} -> {"c#{i}", cell.(i * 3)} end)
      values = %{"p" => p, "level" => level, "sort" => sort, "pick" => pick, "window" => window}
      lat = source("lat", rows: rows(n), mode: mode, supports: supports)
      env = [width: width, row_height: row_height, ceiling: ceiling]
      {cells, values, lat, env}
    end
  end

  defp derived(lat) do
    {%Rows{rows: rows}, nil} = lat

    {:ok, delivery} =
      Delivery.new(rows, types: %{"t" => :time, "v" => :number, "host" => :category})

    {%Output{schema: Rows.default_schema(), delivery: delivery}, nil}
  end

  # The surface validated with every source there, and the sources it's fetched with: one
  # gone since validation.
  defp setup_case({cells, values, lat, env}) do
    validation = %{
      "lat" => lat,
      "down" => source("down", mode: :error),
      "gone" => source("gone", []),
      "derived" => derived(lat)
    }

    {:ok, s} = Surface.new(name: "r", state: @state, cells: cells)
    {:ok, v} = Surface.validate(s, @registry, validation)
    {:ok, st} = State.new(v)
    st = %{st | values: Map.merge(st.values, values)}
    sources = Map.delete(validation, "gone")
    {v, Keyword.merge(env, sources: sources, now: @now, state: st)}
  end

  defp sent(acc \\ []) do
    receive do
      {:request, name, request} -> sent([{name, request} | acc])
    after
      0 -> Enum.sort(acc)
    end
  end

  # The requests fetching sends for the readers: those equal but for the budget pool at
  # the largest of theirs.
  # Without a manager a derived source's output sends nothing; through one, every pooled
  # request is a window (`:all`).
  defp pooled(readers, which \\ :sent) do
    for %{reader: {kind, name, request}} <- readers, kind in [:source, :derived] do
      {name, request}
    end
    |> Enum.group_by(fn {name, request} -> {name, %{request | budget: nil}} end)
    |> Enum.map(fn {{name, request}, group} ->
      {name, %{request | budget: group |> Enum.map(&elem(&1, 1).budget) |> Enum.max()}}
    end)
    |> Enum.reject(fn {name, _request} -> which == :sent and name == "derived" end)
    |> Enum.sort()
  end

  @tag verifies: "fetch-readers"
  property "the requests fetch/2 sends are readers/2's, pooled at the largest budget" do
    check all(c <- case_gen(), max_runs: 150) do
      {v, env} = setup_case(c)
      sent()

      assert {:ok, readers} = Surface.readers(v, env)
      fetched = Surface.fetch(v, env)
      assert sent() == pooled(readers)

      # Reading order: each cell in the surface's order, its slots by name.
      expected =
        for cell <- v.order,
            slot <- v.cells[cell].slots |> Map.keys() |> Enum.sort(),
            do: {cell, slot}

      assert Enum.map(readers, &{&1.cell, &1.slot}) == expected

      st = env[:state]

      for %{cell: cell, slot: slot, reader: reader} <- readers do
        case reader do
          {:state, "pick"} ->
            assert Delivery.rows!(fetched[cell].deliveries[slot]) ==
                     if(st.values["pick"], do: [%{"pick" => st.values["pick"]}], else: [])

          {:invalid, [_ | _]} ->
            refute Map.has_key?(fetched[cell].deliveries, slot)
            assert fetched[cell].drawn in [:down, :invalid]

          {kind, name, %Request{} = request} ->
            assert kind == if(name == "derived", do: :derived, else: :source)
            # Bound values resolved, the budget clamped to the ceiling.
            assert request.params == bound(v, cell, slot, st)
            assert request.budget <= env[:ceiling]
            assert request.now == @now
        end
      end
    end
  end

  # #443: a manager's reader over the same sources gives every cell what the direct path
  # gives it, and is asked each pooled request once, the requests the sources were sent.
  @tag verifies: "fetch-manager"
  property "fetch/2 through a manager answers what fetching the sources answers" do
    check all(c <- case_gen(), max_runs: 150) do
      {v, env} = setup_case(c)
      direct = Surface.fetch(v, env)
      sent()

      manager = {Macaw.Test.Reader, %Macaw.Test.Reader{sources: env[:sources], notify: self()}}
      assert Surface.fetch(v, Keyword.put(env, :manager, manager)) == direct

      {:ok, readers} = Surface.readers(v, env)
      assert windows() == pooled(readers, :all)
      sent()
    end
  end

  defp windows(acc \\ []) do
    receive do
      {:window, name, request} -> windows([{name, request} | acc])
    after
      0 -> Enum.sort(acc)
    end
  end

  defp bound(v, cell, slot, st) do
    binding = v.cells[cell].slots[slot]

    case binding.bound do
      %{"p" => name} -> %{"p" => st.values[name]}
      _literal -> binding.params
    end
  end

  @tag verifies: "fetch-drawn-status"
  property "each cell's drawn state from fetch/2 is its slots' drawn/2 picked" do
    check all(c <- case_gen(), max_runs: 150) do
      {v, env} = setup_case(c)
      {:ok, readers} = Surface.readers(v, env)
      fetched = Surface.fetch(v, env)
      sent()

      for cell <- v.order do
        states =
          for %{cell: ^cell, slot: slot, reader: reader} <- readers do
            delivery = fetched[cell].deliveries[slot]

            status =
              case {reader, delivery} do
                {{:invalid, faults}, nil} -> {:invalid, faults}
                {{:source, "down", _request}, nil} -> {:down, {:error, :down}}
                {_reader, %Delivery{}} -> :live
              end

            {:ok, state} = Surface.drawn(status, delivery)
            state
          end

        assert fetched[cell].drawn == Drawn.pick(states)
      end
    end
  end

  @tag verifies: "fetch-readers"
  test "a state-bound slot is a state reader; an invalid reader names its faults by path" do
    {v, env} =
      setup_case(
        {%{
           "c" => %{
             component: "test.reader",
             place: %{x: 0, y: 0, w: 6, h: 1},
             settings: %{"level" => {:state, "level"}, "sort" => {:state, "sort"}},
             slots: %{
               "a" => %{source: "lat", fields: %{"y" => "v"}, params: %{"p" => {:state, "p"}}},
               "b" => %{source: "gone"}
             }
           },
           "k" => %{
             component: "test.counter",
             place: %{x: 6, y: 0, w: 2, h: 1},
             slots: %{"rows" => %{source: {:state, "pick"}}}
           }
         }, %{"level" => 0, "sort" => "nope", "p" => "x"}, source("lat", rows: rows(3)),
         [ceiling: 100]}
      )

    assert {:ok, [a, b, k]} = Surface.readers(v, env)
    assert {:invalid, faults} = a.reader
    assert {[:cells, "c", :slots, "a", :budget], {:bad_budget, 0}} in faults
    assert {[:cells, "c", :slots, "a", :order, 0], {:unknown_field, "nope"}} in faults
    assert {[:cells, "c", :slots, "a", :params, "p"], {:type, :number}} in faults
    assert {:invalid, _faults} = b.reader
    assert k == %{cell: "k", slot: "rows", reader: {:state, "pick"}, clamped: false}

    # Wide and fine: a's budget at its size, clamped, its role order resolved through its
    # binding; b binds no role, so the same order is b's fault.
    st = %{env[:state] | values: %{env[:state].values | "level" => 1, "sort" => "role", "p" => 2}}
    assert {:ok, [a, b, _k]} = Surface.readers(v, Keyword.put(env, :state, st))
    assert {:source, "lat", request} = a.reader
    assert request.budget == 100 and a.clamped
    assert request.order == [{"v", :asc}]
    assert request.params == %{"p" => 2}
    assert request.viewer == nil and request.now == @now

    assert b.reader ==
             {:invalid,
              [{[:cells, "c", :slots, "b", :order], {:bad_order, [{{:role, "y"}, :asc}]}}]}

    # With no fault of its own, b's source gone since validation is its fault.
    st = %{st | values: %{st.values | "sort" => "", "level" => 100}}
    assert {:ok, [a, b, _k]} = Surface.readers(v, Keyword.put(env, :state, st))
    assert {:source, "lat", %Request{budget: 6, order: []}} = a.reader
    refute a.clamped

    assert b.reader ==
             {:invalid, [{[:cells, "c", :slots, "b", :source], {:unknown_source, "gone"}}]}
  end

  @tag verifies: "fetch-readers"
  test "a bad env answers its faults by key, a missing now or ceiling among them, never a raise" do
    {v, env} =
      setup_case(
        {%{
           "k" => %{
             component: "test.counter",
             place: %{x: 0, y: 0, w: 1, h: 1},
             slots: %{"rows" => %{source: {:state, "pick"}}}
           }
         }, %{}, source("lat", []), [ceiling: 10]}
      )

    assert Surface.readers(v, Keyword.drop(env, [:now, :ceiling])) ==
             {:error, [{[:ceiling], :required}, {[:now], :required}]}

    assert Surface.readers(v, Keyword.merge(env, ceiling: 0, width: -1)) ==
             {:error, [{[:ceiling], {:type, :pos_integer}}, {[:width], {:type, :pos_number}}]}

    assert Surface.readers(v, Keyword.put(env, :state, :nope)) ==
             {:error, [{[:state], {:type, :state}}]}

    # #385: a key given twice is its fault, whichever entry is good.
    assert Surface.readers(v, env ++ [heading_level: nil, heading_level: 1]) ==
             {:error, [{[:heading_level], :duplicate}]}

    assert Surface.readers(v, [:x]) == {:error, [{[], {:type, :keyword}}]}
    assert Surface.readers(v, %{}) == {:error, [{[], {:type, :keyword}}]}
    assert Surface.readers(:nope, env) == {:error, [{[:validated], {:type, :validated}}]}
  end

  @tag verifies: "fetch-drawn-status"
  test "drawn/2 draws each status and delivery in the one precedence, an unknown form a fault" do
    {:ok, some} = Delivery.new([%{"v" => 1.0}])
    {:ok, none} = Delivery.new([])
    stale = %{some | served: %{some.served | stale: true}}
    capped = %{some | served: %{some.served | capped: true}}
    reduced = %{some | served: %{some.served | reduced_by: :runtime}}
    stale_capped = %{capped | served: %{capped.served | stale: true}}
    empty_capped = %{none | served: %{none.served | capped: true, stale: true}}

    assert Surface.drawn(:live, some) == {:ok, :live}
    assert Surface.drawn(:live, none) == {:ok, :no_data}
    assert Surface.drawn(:live, nil) == {:ok, :no_data}
    assert Surface.drawn(:live, stale) == {:ok, :stale}
    assert Surface.drawn(:live, capped) == {:ok, :capped}
    assert Surface.drawn(:live, reduced) == {:ok, :capped}
    assert Surface.drawn(:live, stale_capped) == {:ok, :stale}
    assert Surface.drawn(:live, empty_capped) == {:ok, :no_data}
    assert Surface.drawn(:stale, some) == {:ok, :stale}
    assert Surface.drawn(:stale, nil) == {:ok, :stale}
    assert Surface.drawn(:loading, some) == {:ok, :loading}
    assert Surface.drawn({:down, :timeout}, some) == {:ok, :down}
    assert Surface.drawn({:down, {:derived, ["x"], :raised}}, some) == {:ok, :stale}
    assert Surface.drawn({:down, {:derived, ["x"], :raised}}, nil) == {:ok, :down}
    assert Surface.drawn({:invalid, [{[:x], :y}]}, some) == {:ok, :invalid}

    assert Surface.drawn(:nope, some) == {:error, [{[:status], :unknown_status}]}
    assert Surface.drawn({:invalid, :x}, nil) == {:error, [{[:status], :unknown_status}]}
    assert Surface.drawn(:live, %{rows: []}) == {:error, [{[:delivery], {:type, :delivery}}]}
    assert Surface.drawn(:loading, "rows") == {:error, [{[:delivery], {:type, :delivery}}]}
  end
end
