defmodule Macaw.SurfaceCellTest do
  # One cell as cells/3 builds it, at that cell's cost (spec/06 §3.6). Not async: a count
  # of reductions wants no other test loading code.
  use ExUnit.Case
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Test.{Calls, Rows, Work}

  @now ~U[2026-11-16 12:00:00Z]
  @registry Registry.new!([Macaw.Builtin, Macaw.Test.SurfacePackage])

  defp rows(n),
    do:
      for(
        i <- 1..n//1,
        do: %{"t" => DateTime.add(@now, -i * 60), "v" => i * 1.0, "host" => "h#{rem(i, 3)}"}
      )

  defp sources(n), do: %{"lat" => {%Rows{rows: rows(n), name: "lat"}, nil}}

  defp cell_gen do
    one_of([
      map(string(:printable, min_length: 1, max_length: 8), fn text ->
        %{component: "test.note", settings: %{"text" => text}}
      end),
      constant(%{
        component: "test.series",
        slots: %{"points" => %{source: "lat", fields: %{"y" => "v"}}}
      }),
      constant(%{component: "test.counter", slots: %{"rows" => %{source: {:state, "pick"}}}}),
      constant(%{component: "test.counter", slots: %{"rows" => %{source: "lat"}}}),
      constant(%{component: "macaw.table", source: "lat"})
    ])
  end

  # A surface of up to six cells under a built-in layout, with or without a title, and the
  # env it renders in: mode, heading level, sizes, links, the state's pick and, for some
  # contained cells, a value given.
  defp case_gen do
    gen all(
          cells <- list_of(cell_gen(), min_length: 1, max_length: 6),
          layout <- member_of([:grid, :stack, :flow]),
          title <- one_of([constant(nil), string(:printable, min_length: 1, max_length: 10)]),
          widths <- list_of(tuple({integer(0..6), integer(1..6), integer(1..2)}), length: 6),
          mode <- member_of([:socketless, :live]),
          level <- integer(1..6),
          width <- integer(200..4_000),
          row_height <- integer(20..120),
          links? <- boolean(),
          given? <- boolean(),
          pick <- one_of([constant(nil), integer(0..9)]),
          n <- integer(0..30)
        ) do
      names = for i <- 0..(length(cells) - 1), do: "c#{i}"

      cells =
        for {{cell, name}, {x, w, h}} <- Enum.zip(Enum.zip(cells, names), widths), into: %{} do
          y = String.to_integer(String.trim_leading(name, "c")) * 2

          if layout == :grid,
            do: {name, Map.put(cell, :place, %{x: x, y: y, w: w, h: h})},
            else: {name, cell}
        end

      layout = if layout == :grid, do: :grid, else: {layout, order: Enum.reverse(names)}
      attrs = [name: "s", layout: layout, cells: cells, state: %{"pick" => %{type: :number}}]
      attrs = if title, do: Keyword.put(attrs, :title, title), else: attrs
      links = if links?, do: [links: [to: &("/s?" <> Plug.Conn.Query.encode(&1))]], else: []
      values = if given?, do: [values: Map.new(names, &{&1, %{given: &1}})], else: []

      env =
        [mode: mode, heading_level: level, width: width, row_height: row_height, now: @now] ++
          links ++ values

      {attrs, env, pick, n}
    end
  end

  defp setup_case({attrs, env, pick, n}) do
    sources = sources(n)
    {:ok, s} = Surface.new(attrs)
    {:ok, v} = Surface.validate(s, @registry, sources)
    {:ok, st} = State.new(v)
    st = %{st | values: Map.put(st.values, "pick", pick)}
    env = Keyword.merge(env, sources: sources, ceiling: 1_000, state: st)
    {v, Surface.fetch(v, env), env}
  end

  # A cell's assigns hold its context, whose link builder is a closure made per call: equal
  # in what it answers, not as a term. Compared as each event's href instead.
  defp comparable(cell) do
    context = cell.assigns.context

    link =
      context.link &&
        context.link.(%{name: "pick", instance: cell.instance, value: 3, identity: nil})

    put_in(cell.assigns.context, %{context | link: link})
  end

  @tag verifies: "render-cell"
  property "cell/4 is cells/3's entry of its name, over generated surfaces and envs" do
    check all(c <- case_gen(), max_runs: 100) do
      {v, fetched, env} = setup_case(c)
      {:ok, cells} = Surface.cells(v, fetched, env)

      for entry <- cells do
        assert {:ok, cell} = Surface.cell(v, entry.name, fetched, env)
        assert comparable(cell) == comparable(entry)
      end

      # Only its own entry of fetched is read: the others may be missing.
      for entry <- cells do
        own = Map.take(fetched, [entry.name])
        assert {:ok, cell} = Surface.cell(v, entry.name, own, env)
        assert comparable(cell) == comparable(entry)
      end
    end
  end

  @tag verifies: "render-cell"
  test "cell/4 answers an unknown name and cells/3's faults as values, never a raise" do
    sources = sources(2)

    {:ok, s} =
      Surface.new(
        name: "s",
        cells: %{"n" => %{component: "test.note"}},
        layout: {:stack, order: ["n"]}
      )

    {:ok, v} = Surface.validate(s, @registry, sources)
    env = [sources: sources, now: @now, ceiling: 1_000]
    fetched = Surface.fetch(v, env)

    assert {:ok, %{name: "n", instance: "s-n"}} = Surface.cell(v, "n", fetched, env)
    assert Surface.cell(v, "nope", fetched, env) == {:error, [{[:name], {:unknown_cell, "nope"}}]}
    assert Surface.cell(v, :n, fetched, env) == {:error, [{[:name], {:unknown_cell, :n}}]}

    assert Surface.cell(v, "n", fetched, Keyword.delete(env, :now)) ==
             {:error, [{[:now], :required}]}

    assert {:error, faults} = Surface.cell(v, "n", fetched, env ++ [width: 0, values: []])
    assert {[:width], {:type, :pos_number}} in faults
    assert {[:values], {:type, :map}} in faults

    assert Surface.cell(v, "n", %{}, env) == {:error, [{[:fetched, "n"], :required}]}

    assert Surface.cell(v, "n", %{"n" => :x}, env) ==
             {:error, [{[:fetched, "n"], {:type, :fetched}}]}

    assert Surface.cell(v, "n", fetched, Keyword.put(env, :state, :nope)) ==
             {:error, [{[:state], {:type, :state}}]}

    assert Surface.cell(v, "n", :x, env) == {:error, [{[:fetched], {:type, :map}}]}
    assert Surface.cell(v, "n", fetched, [:x]) == {:error, [{[], {:type, :keyword}}]}
    assert Surface.cell(:x, "n", fetched, env) == {:error, [{[:validated], {:type, :validated}}]}
  end

  @tag verifies: "render-cells-some"
  property "cells/4 is cells/3's entry of each name in the order named, over generated surfaces" do
    check all(c <- case_gen(), picks <- list_of(integer(0..5), max_length: 8), max_runs: 100) do
      {v, fetched, env} = setup_case(c)
      {:ok, cells} = Surface.cells(v, fetched, env)
      by_name = Map.new(cells, &{&1.name, comparable(&1)})
      names = for i <- picks, i < length(v.order), do: Enum.at(v.order, i)

      assert {:ok, some} = Surface.cells(v, names, fetched, env)
      assert Enum.map(some, &comparable/1) == Enum.map(names, &Map.fetch!(by_name, &1))

      # Only the named cells' entries of fetched are read.
      assert {:ok, again} = Surface.cells(v, names, Map.take(fetched, names), env)
      assert Enum.map(again, &comparable/1) == Enum.map(some, &comparable/1)

      # cells/3 is cells/4 over the reading order.
      assert {:ok, all} = Surface.cells(v, v.order, fetched, env)
      assert Enum.map(all, &comparable/1) == Enum.map(cells, &comparable/1)
    end
  end

  @tag verifies: "render-cells-some"
  test "cells/4 answers unknown names, names that aren't a list and cells/3's faults as values" do
    sources = sources(2)

    {:ok, s} =
      Surface.new(
        name: "s",
        cells: %{"n" => %{component: "test.note"}, "m" => %{component: "test.note"}},
        layout: {:stack, order: ["n", "m"]}
      )

    {:ok, v} = Surface.validate(s, @registry, sources)
    env = [sources: sources, now: @now, ceiling: 1_000]
    fetched = Surface.fetch(v, env)

    assert {:ok, [%{name: "m"}, %{name: "n"}]} = Surface.cells(v, ["m", "n"], fetched, env)
    assert Surface.cells(v, [], fetched, env) == {:ok, []}

    assert Surface.cells(v, ["n", "x", :y], fetched, env) ==
             {:error, [{[:names], {:unknown_cell, "x"}}, {[:names], {:unknown_cell, :y}}]}

    assert Surface.cells(v, "n", fetched, env) == {:error, [{[:names], {:type, :list}}]}

    assert Surface.cells(v, ["n"], fetched, Keyword.delete(env, :now)) ==
             {:error, [{[:now], :required}]}

    assert Surface.cells(v, ["n"], %{}, env) == {:error, [{[:fetched, "n"], :required}]}
    assert Surface.cells(v, ["n"], fetched, [:x]) == {:error, [{[], {:type, :keyword}}]}

    assert Surface.cells(:x, ["n"], fetched, env) ==
             {:error, [{[:validated], {:type, :validated}}]}
  end

  @tag verifies: "render-cells-some"
  test "re-rendering k cells through cells/4 judges the env once, where k cell/4 calls judge it k times" do
    {v, fetched, env} = wide(40)
    names = for i <- 1..10, do: "c#{i}"
    judged = {Macaw.Surface.Cells, :context_env, 3}

    {{:ok, some}, once} = Calls.count(judged, fn -> Surface.cells(v, names, fetched, env) end)

    {each, k} =
      Calls.count(judged, fn ->
        for name <- names, do: elem(Surface.cell(v, name, fetched, env), 1)
      end)

    assert Enum.map(some, &comparable/1) == Enum.map(each, &comparable/1)
    assert once == 1, "cells/4 of 10 cells judged the env #{once} times"
    assert k == 10

    shared = reductions(fn -> Surface.cells(v, names, fetched, env) end)
    apart = reductions(fn -> for name <- names, do: Surface.cell(v, name, fetched, env) end)
    assert shared < apart, "10 cells cost #{shared} reductions through cells/4, #{apart} apart"
    # Measured 2026-11-18: 7,301 reductions through cells/4, 13,968 as ten cell/4 calls; the
    # bound is about twice it.
    assert shared <= 15_000, "10 cells cost #{shared} reductions through cells/4"
  end

  @tag verifies: "render-values-once"
  property "values/3 is each contained cell's value, and a render given it is the render without" do
    check all(c <- case_gen(), max_runs: 100) do
      {v, fetched, env} = setup_case(c)
      # The values the generator hands are placeholders no component renders.
      env = Keyword.delete(env, :values)
      {:ok, cells} = Surface.cells(v, fetched, env)
      assert {:ok, values} = Surface.values(v, fetched, env)

      contained =
        for cell <- cells, v.cells[cell.name].declarations.isolation == :contained, do: cell

      assert Map.keys(values) |> Enum.sort() == contained |> Enum.map(& &1.name) |> Enum.sort()
      for cell <- contained, do: assert(values[cell.name] == cell.assigns.value)

      given = Keyword.put(env, :values, values)
      {:ok, again} = Surface.cells(v, fetched, given)
      assert Enum.map(again, &comparable/1) == Enum.map(cells, &comparable/1)

      assert Surface.render(v, fetched, given) |> Phoenix.HTML.safe_to_string() ==
               Surface.render(v, fetched, env) |> Phoenix.HTML.safe_to_string()
    end
  end

  @tag verifies: "render-values-once"
  test "a render given values/3 runs no transition, and costs less than one that builds them" do
    {v, fetched, env} = wide(40)
    env = Keyword.delete(env, :links)
    {:ok, values} = Surface.values(v, fetched, env)
    assert map_size(values) > 0
    given = [{:values, values} | env]
    init = {Macaw.Component, :init, :_}

    {built, inits} = Calls.count(init, fn -> Surface.render(v, fetched, env) end)
    {reused, none} = Calls.count(init, fn -> Surface.render(v, fetched, given) end)

    assert Phoenix.HTML.safe_to_string(reused) == Phoenix.HTML.safe_to_string(built)
    assert inits == map_size(values)
    assert none == 0, "a render given values/3 ran init #{none} times"

    plain = reductions(fn -> Surface.render(v, fetched, env) end)
    held = reductions(fn -> Surface.render(v, fetched, given) end)
    assert held < plain, "a render given values cost #{held} reductions, #{plain} without"
    # Measured 2026-11-18: 72,670 reductions given values/3's answer, 76,978 without (most of
    # this surface is pure cells); the bound is about twice it.
    assert held <= 145_000, "a render given values cost #{held} reductions"
  end

  @tag verifies: "render-values-once"
  test "values/3 answers cells/3's faults as values, never a raise" do
    {v, fetched, env} = wide(10)

    assert Surface.values(v, fetched, Keyword.delete(env, :now)) ==
             {:error, [{[:now], :required}]}

    assert Surface.values(v, fetched, [:x]) == {:error, [{[], {:type, :keyword}}]}
    assert Surface.values(:x, fetched, env) == {:error, [{[:validated], {:type, :validated}}]}
  end

  @tag verifies: "render-judged-once"
  test "render/2 judges its env once, resolves its state once and builds the preferences once" do
    {v, _fetched, env} = wide(10)
    # Without state:, the state is built from its initial values, once.
    env = Keyword.delete(env, :state)
    calls = fn mfa -> elem(Calls.count(mfa, fn -> Surface.render(v, env) end), 1) end

    assert calls.({Macaw.Surface.Env, :duplicate_faults, 1}) == 1
    assert calls.({Macaw.State, :resolve, 2}) == 1
    assert calls.({Macaw.State.Preferences, :context, 1}) == 1

    {work, html} = Work.reductions(fn -> Surface.render(v, env) end)
    assert Phoenix.HTML.safe_to_string(html) =~ ~s(id="s-series")
    # Measured 2026-11-18: 73,204 reductions judging the env three times, 70,542 judging it
    # once; the bound is about twice it.
    assert work <= 145_000, "render/2 of 10 cells cost #{work} reductions"
  end

  @tag verifies: "render-judged-once"
  test "judged once, each fault of the env is still answered once, at its key" do
    {v, fetched, env} = wide(10)

    for {bad, fault} <- [
          {[now: @now], {[:now], :duplicate}},
          {[width: 0], {[:width], {:type, :pos_number}}},
          {[heading_level: 9], {[:heading_level], :not_a_level}}
        ] do
      assert Surface.cells(v, fetched, env ++ bad) == {:error, [fault]}, inspect(bad)
      assert Surface.readers(v, env ++ bad) == {:error, [fault]}, inspect(bad)
    end

    assert Surface.chrome(v, env ++ [heading_level: 9]) ==
             {:error, [{[:heading_level], :not_a_level}]}

    # A value only fetching reads is fetching's fault alone.
    unbounded = Keyword.delete(env, :ceiling) ++ [ceiling: 0]
    assert Surface.readers(v, unbounded) == {:error, [{[:ceiling], {:type, :pos_integer}}]}
    assert {:ok, _cells} = Surface.cells(v, fetched, unbounded)
  end

  # A surface of `n` cells on the grid: one series over `lat`, the cell measured, and
  # `n - 1` others of every kind, a contained counter bound to the state among them.
  defp wide(n) do
    others = [
      %{component: "test.note", settings: %{"text" => "x"}},
      %{component: "test.counter", slots: %{"rows" => %{source: {:state, "pick"}}}},
      %{component: "test.counter", slots: %{"rows" => %{source: "lat"}}},
      %{component: "macaw.table", source: "lat"}
    ]

    cells =
      Map.new(1..(n - 1), fn i ->
        {"c#{i}",
         Map.put(Enum.at(others, rem(i, 4)), :place, %{
           x: rem(i, 12),
           y: div(i, 12) + 2,
           w: 1,
           h: 1
         })}
      end)

    series = %{
      component: "test.series",
      place: %{x: 0, y: 0, w: 12, h: 2},
      slots: %{"points" => %{source: "lat", fields: %{"y" => "v"}}}
    }

    sources = sources(20)

    {:ok, s} =
      Surface.new(
        name: "s",
        title: "Wide",
        cells: Map.put(cells, "series", series),
        state: %{"pick" => %{type: :number}}
      )

    {:ok, v} = Surface.validate(s, @registry, sources)
    {:ok, state} = State.new(v)
    links = [links: [to: &("/s?" <> Plug.Conn.Query.encode(&1))]]
    env = [sources: sources, ceiling: 1_000, now: @now, state: state] ++ links
    {v, Surface.fetch(v, env), env}
  end

  # The least of several counts of one call's reductions, each in a process of its own whose
  # heap already holds what the call allocates, so no collection is counted.
  defp reductions(fun) do
    for _run <- 1..5 do
      parent = self()

      {pid, monitor} =
        :erlang.spawn_opt(
          fn ->
            {:reductions, before} = Process.info(self(), :reductions)
            result = fun.()
            {:reductions, after_} = Process.info(self(), :reductions)
            send(parent, {self(), after_ - before, result})
          end,
          [:monitor, min_heap_size: 100_000]
        )

      receive do
        {^pid, work, _result} ->
          receive do: ({:DOWN, ^monitor, :process, ^pid, _reason} -> :ok)
          work
      end
    end
    |> Enum.min()
  end

  @tag verifies: "render-cell"
  test "one cell costs the same reductions on a 10-cell surface as on a 400-cell one" do
    {small, small_fetched, small_env} = wide(10)
    {large, large_fetched, large_env} = wide(400)

    assert {:ok, few_cell} = Surface.cell(small, "series", small_fetched, small_env)
    assert {:ok, many_cell} = Surface.cell(large, "series", large_fetched, large_env)
    assert few_cell.assigns.deliveries == many_cell.assigns.deliveries

    for name <- ["series", "c2", "c3"] do
      few = reductions(fn -> Surface.cell(small, name, small_fetched, small_env) end)
      many = reductions(fn -> Surface.cell(large, name, large_fetched, large_env) end)
      whole = reductions(fn -> Surface.cells(large, large_fetched, large_env) end)

      assert many <= few * 1.1,
             "#{name} cost #{many} reductions on 400 cells and #{few} on 10"

      assert many * 50 <= whole, "#{name} cost #{many} reductions; all 400 cost #{whole}"
    end
  end
end
