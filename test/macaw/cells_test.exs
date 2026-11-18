defmodule Macaw.CellsTest do
  # A surface's cells and chrome, the parts render/3 is defined over (spec/06 §3.6).
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.{Registry, State, Surface}
  alias Macaw.Component.{Assigns, Context}
  alias Macaw.Test.Rows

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

  # A surface of up to four cells under a built-in layout, with or without a title, and
  # the env it renders in: mode, heading level, sizes, links and the state's pick.
  defp case_gen do
    gen all(
          cells <- list_of(cell_gen(), min_length: 1, max_length: 4),
          layout <- member_of([:grid, :stack, :flow]),
          title <- one_of([constant(nil), string(:printable, min_length: 1, max_length: 10)]),
          places <- list_of(tuple({integer(0..6), integer(1..6), integer(1..2)}), length: 4),
          mode <- member_of([:socketless, :live]),
          level <- integer(1..6),
          width <- integer(200..4_000),
          row_height <- integer(20..120),
          links? <- boolean(),
          pick <- one_of([constant(nil), integer(0..9)]),
          n <- integer(0..30)
        ) do
      names = for i <- 0..(length(cells) - 1), do: "c#{i}"

      cells =
        for {{cell, name}, {x, w, h}} <- Enum.zip(Enum.zip(cells, names), places), into: %{} do
          if layout == :grid,
            do:
              {name,
               Map.put(cell, :place, %{
                 x: x,
                 y: String.to_integer(String.trim_leading(name, "c")) * 2,
                 w: w,
                 h: h
               })},
            else: {name, cell}
        end

      layout = if layout == :grid, do: :grid, else: {layout, order: Enum.reverse(names)}
      attrs = [name: "s", layout: layout, cells: cells, state: %{"pick" => %{type: :number}}]
      attrs = if title, do: Keyword.put(attrs, :title, title), else: attrs
      links = if links?, do: [links: [to: &("/s?" <> Plug.Conn.Query.encode(&1))]], else: []

      env =
        [mode: mode, heading_level: level, width: width, row_height: row_height, now: @now] ++
          links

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

  # The markup a runtime writes from the two answers: the chrome's opening, each cell's
  # component render in its div, the chrome's closing.
  defp assembled(v, fetched, env) do
    {:ok, %{open: {:safe, open}, close: {:safe, close}}} = Surface.chrome(v, env)
    {:ok, cells} = Surface.cells(v, fetched, env)

    markup =
      for c <- cells do
        [
          ~s(<div class="#{c.classes}" id="#{c.instance}">),
          c.module.render(c.kind, c.assigns) |> Phoenix.HTML.Safe.to_iodata(),
          "</div>"
        ]
      end

    IO.iodata_to_binary([open, markup, close])
  end

  @tag verifies: "render-cells-chrome"
  property "render/3's markup is chrome/2's open, each of cells/3's cells in its div, and its close, byte for byte" do
    check all(c <- case_gen(), max_runs: 100) do
      {v, fetched, env} = setup_case(c)
      html = Surface.render(v, fetched, env) |> Phoenix.HTML.safe_to_string()
      assert assembled(v, fetched, env) == html

      {:ok, cells} = Surface.cells(v, fetched, env)
      assert Enum.map(cells, & &1.name) == v.order
      assert Enum.map(cells, & &1.instance) == Enum.map(v.order, &"s-#{&1}")

      for cell <- cells do
        assert cell.module == v.cells[cell.name].module
        assert cell.kind == (v.surface.cells[cell.name].kind || :content)
        assert Map.keys(cell.assigns) |> Enum.sort() == Enum.sort(Assigns.keys())
        assert %Context{mode: mode, instance: instance} = cell.assigns.context
        assert mode == env[:mode] and instance == cell.instance
        assert cell.assigns.drawn == fetched[cell.name].drawn
      end
    end
  end

  @tag verifies: "render-values"
  test "a contained cell's value given in values: is its value as given, and render/3 renders it" do
    sources = sources(3)

    {:ok, s} =
      Surface.new(
        name: "s",
        cells: %{
          "k" => %{
            component: "test.counter",
            place: %{x: 0, y: 0, w: 4, h: 1},
            slots: %{"rows" => %{source: "lat"}}
          },
          "n" => %{component: "test.note", place: %{x: 4, y: 0, w: 4, h: 1}}
        }
      )

    {:ok, v} = Surface.validate(s, @registry, sources)
    env = [sources: sources, now: @now, ceiling: 1_000]
    fetched = Surface.fetch(v, env)

    # Without values: the value built by its transitions, init, the delivery, its size.
    assert {:ok, [k, n]} = Surface.cells(v, fetched, env)
    assert k.assigns.value == %{rows: 3, size: {400.0, 64}, instance: "s-k"}
    assert k.assigns.deliveries == %{}
    assert n.assigns.value == nil

    # Given: as it is, with no transition run; a pure cell's entry is no value of its own.
    given = %{rows: 99, size: {1, 1}, instance: "given"}
    env = Keyword.put(env, :values, %{"k" => given, "n" => :ignored})
    assert {:ok, [k, n]} = Surface.cells(v, fetched, env)
    assert k.assigns.value == given and k.assigns.deliveries == %{}
    assert n.assigns.value == nil
    html = Surface.render(v, fetched, env) |> Phoenix.HTML.safe_to_string()
    assert html =~ "<p>99 rows</p>"
    assert html == assembled(v, fetched, env)
  end

  @tag verifies: "render-cells-faults"
  test "cells/3 and chrome/2 answer a bad env, values and fetched as faults by key, never a raise" do
    sources = sources(2)

    {:ok, s} =
      Surface.new(
        name: "s",
        title: "T",
        cells: %{"n" => %{component: "test.note"}},
        layout: {:stack, order: ["n"]}
      )

    {:ok, v} = Surface.validate(s, @registry, sources)
    env = [sources: sources, now: @now, ceiling: 1_000]
    fetched = Surface.fetch(v, env)

    assert Surface.cells(v, fetched, Keyword.delete(env, :now)) ==
             {:error, [{[:now], :required}]}

    assert {:error, faults} =
             Surface.cells(v, fetched, env ++ [width: 0, mode: :nope, values: [], links: :x])

    assert {[:width], {:type, :pos_number}} in faults
    assert {[:mode], {:unknown_mode, :nope}} in faults
    assert {[:values], {:type, :map}} in faults
    assert {[:links], {:type, :keyword}} in faults

    assert Surface.cells(v, %{}, env) == {:error, [{[:fetched, "n"], :required}]}
    assert Surface.cells(v, %{"n" => :x}, env) == {:error, [{[:fetched, "n"], {:type, :fetched}}]}

    assert Surface.cells(v, %{"n" => %{deliveries: %{}, drawn: :nope}}, env) ==
             {:error, [{[:fetched, "n", :drawn], {:type, :drawn}}]}

    assert Surface.cells(v, fetched, Keyword.put(env, :state, :nope)) ==
             {:error, [{[:state], {:type, :state}}]}

    assert Surface.cells(v, :x, env) == {:error, [{[:fetched], {:type, :map}}]}
    assert Surface.cells(v, fetched, [:x]) == {:error, [{[], {:type, :keyword}}]}
    assert Surface.cells(:x, fetched, env) == {:error, [{[:validated], {:type, :validated}}]}

    assert {:ok, %{open: {:safe, _}, close: {:safe, "</div></div>"}}} = Surface.chrome(v, env)
    assert Surface.chrome(v, heading_level: 9) == {:error, [{[:heading_level], :not_a_level}]}
    assert Surface.chrome(v, %{}) == {:error, [{[], {:type, :keyword}}]}

    # #385: a key given twice is its fault, so no reader judges one entry and uses the other.
    twice = [heading_level: nil, heading_level: 1]
    assert {:error, faults} = Surface.cells(v, fetched, env ++ twice)
    assert {[:heading_level], :duplicate} in faults
    assert Surface.cell(v, "n", fetched, env ++ twice) == Surface.cells(v, fetched, env ++ twice)
    assert Surface.chrome(v, twice) == {:error, [{[:heading_level], :duplicate}]}
    assert Surface.chrome(:x, []) == {:error, [{[:validated], {:type, :validated}}]}

    {:ok, %{open: open}} = Surface.chrome(v, heading_level: 3)

    assert Phoenix.HTML.safe_to_string(open) ==
             ~s(<div class="mw-surface" id="s"><h3 class="mw-surface-title">T</h3><div class="mw-stack">)
  end
end
