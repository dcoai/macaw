defmodule Macaw.PackedReadsTest do
  # A delivery packed once, at fetch, and the built-ins reading its columns, never its rows
  # (spec/06 §3.5, spec/05 §6, §6.1, #381). Not async: counts of reductions and of calls
  # want no other test loading or purging code.
  use ExUnit.Case, async: false

  alias Macaw.{Registry, Surface}
  alias Macaw.Builtin.Table
  alias Macaw.Data.{Delivery, Schema}
  alias Macaw.Test.{Calls, Renders, Rows, Work}

  @now ~U[2026-11-02 00:00:00Z]
  @registry Registry.new!([Macaw.Builtin])

  @schema Schema.new!(%{
            "t" => %{type: :time},
            "v" => %{type: :number, quantity: :duration, unit: "ms"},
            "host" => %{type: :category, identity: true},
            "state" => %{type: :category, values: ["up", "down"], status: %{"down" => :bad}}
          })

  @rows for i <- 0..29,
            do: %{
              "t" => DateTime.add(@now, -i * 60, :second),
              "v" => if(rem(i, 7) == 3, do: nil, else: rem(i * 11, 30) * 1.0),
              "host" => "h#{i}",
              "state" => Enum.at(["up", "down"], rem(i, 2))
            }

  defp cells do
    [
      %{name: "tbl", component: "macaw.table", source: "lat", settings: %{"sort" => "v"}},
      %{name: "stat", component: "macaw.stat", source: "lat", fields: %{"value" => "v"}},
      %{
        name: "feed",
        component: "macaw.feed",
        source: "lat",
        fields: %{"t" => "t", "title" => "host"}
      },
      %{
        name: "grid",
        component: "macaw.status_grid",
        source: "lat",
        fields: %{"name" => "host", "status" => "state"}
      }
    ]
  end

  defp validated(rows, supports) do
    sources = %{"lat" => {%Rows{rows: rows, schema: @schema, supports: supports}, nil}}
    {:ok, surface} = Surface.new(name: "ops", cells: cells())
    {:ok, validated} = Surface.validate(surface, @registry, sources)
    {validated, sources}
  end

  @tag verifies: "fetch-packed"
  test "every delivery a fetch hands a cell holds its packed table, and its render packs none" do
    for supports <- [[], [:budget], [:order, :budget]], ceiling <- [1_000, 4] do
      {validated, sources} = validated(@rows, supports)
      env = [sources: sources, now: @now, ceiling: ceiling]
      fetched = Surface.fetch(validated, env)

      for {cell, %{deliveries: deliveries}} <- fetched, {slot, delivery} <- deliveries do
        assert match?(%Delivery{rows: %Macaw.Data.Table{}}, delivery),
               "#{cell}.#{slot} #{inspect(supports)}"
      end

      {{:ok, _cells}, packs} =
        Calls.count({Macaw.Data.Table, :from, :_}, fn ->
          Surface.cells(validated, fetched, env)
        end)

      {html, packs_rendering} =
        Calls.count({Macaw.Data.Table, :from, :_}, fn ->
          Surface.render(validated, fetched, env) |> Phoenix.HTML.safe_to_string()
        end)

      assert packs == 0 and packs_rendering == 0, "#{inspect(supports)}: packed again"
      assert html =~ ~s(<table class="mw-table">)
    end
  end

  @tag verifies: "fetch-packed"
  test "a state reader's delivery is packed too, and rows that don't pack draw no data" do
    # A table bound to a state source: its delivery comes from the state, never fetched.
    {:ok, surface} =
      Surface.new(
        name: "sel",
        state: %{"pick" => %{type: :number, initial: 7}},
        cells: [
          %{
            name: "picked",
            component: "macaw.table",
            slots: %{"rows" => %{source: {:state, "pick"}}}
          }
        ]
      )

    {:ok, validated} = Surface.validate(surface, @registry, %{})
    fetched = Surface.fetch(validated, sources: %{}, now: @now, ceiling: 100)

    assert %{"picked" => %{deliveries: %{"rows" => %Delivery{rows: %Macaw.Data.Table{} = table}}}} =
             fetched

    assert Macaw.Data.Table.column(table, "pick") == [7]

    # Rows a source answers that don't pack as its schema says stay as it gave them, and
    # every cell reading them draws no data, never a crash.
    bad = [%{"t" => @now, "v" => "not a number", "host" => "h", "state" => "up"}]
    {validated, sources} = validated(bad, [])
    env = [sources: sources, now: @now, ceiling: 100]
    fetched = Surface.fetch(validated, env)
    assert %Delivery{rows: [_row]} = fetched["tbl"].deliveries["rows"]

    html = Surface.render(validated, fetched, env) |> Phoenix.HTML.safe_to_string()
    drawn = Regex.scan(~r/data-mw-drawn="([a-z_]+)"/, html, capture: :all_but_first)
    assert drawn == [["no_data"], ["no_data"], ["no_data"], ["no_data"]]
  end

  # A source answering rows with no names to read them by: tuple rows, and no `names:`.
  defmodule Nameless do
    @behaviour Macaw.Data.Source
    defstruct [:rows]
    @impl true
    def describe(_source, _context) do
      schema = Schema.new!(%{"v" => %{type: :number}, "host" => %{type: :category}})
      Macaw.Data.Source.Description.new(schema: schema)
    end

    @impl true
    def fetch(%__MODULE__{rows: rows}, _request), do: Delivery.new(rows)
  end

  @tag verifies: "fetch-packed"
  test "rows with no names draw their cells invalid, macaw_data's fault at the rows' path" do
    rows = [{2.0, "a"}, {1.0, "b"}]

    for settings <- [%{}, %{"sort" => "v", "order" => "desc"}] do
      # macaw_data#357: such rows pack to no table, but the fault at the rows' own path.
      {:ok, delivery} = Delivery.new(rows)
      assert Delivery.table(delivery) == {:error, [{[], :unnamed}]}

      sources = %{"lat" => {%Nameless{rows: rows}, nil}}
      cell = %{name: "tbl", component: "macaw.table", source: "lat", settings: settings}
      {:ok, surface} = Surface.new(name: "ops", cells: [cell])
      {:ok, validated} = Surface.validate(surface, @registry, sources)
      env = [sources: sources, now: @now, ceiling: 100]

      # The pack's fault draws the cell, and finishing never sees the rows.
      {fetched, packs} =
        Calls.returns({Delivery, :table, 2}, fn -> Surface.fetch(validated, env) end)

      assert packs == [{:error, [{[], :unnamed}]}], inspect(settings)

      {_fetched, finishes} =
        Calls.returns({Macaw.Data.Source.Finish, :finish, 3}, fn ->
          Surface.fetch(validated, env)
        end)

      assert finishes == [], inspect(settings)
      assert %{"tbl" => %{drawn: :invalid, deliveries: deliveries}} = fetched
      assert deliveries == %{}

      html =
        Surface.render(validated, Surface.fetch(validated, env), env)
        |> Phoenix.HTML.safe_to_string()

      assert Regex.scan(~r/data-mw-drawn="([a-z_]+)"/, html, capture: :all_but_first) ==
               [["invalid"]]
    end
  end

  @tag verifies: "builtins-packed-reads"
  test "every row-reading built-in renders 1,000 packed rows building no row map and packing nothing" do
    rows = Renders.thousand_rows()

    types = %{"host" => :category, "ms" => :number, "seen" => :time}
    packed = Delivery.new!(Macaw.Data.Table.from!(rows, types: types))

    for {module, settings, binding} <- [
          {Table, %{"identity" => "host", "sort" => "ms"}, %{}},
          {Macaw.Builtin.Stat, %{"reduce" => "mean"}, %{"value" => "ms"}},
          {Macaw.Builtin.Stat, %{"reduce" => "latest"}, %{"value" => "ms", "t" => "seen"}},
          {Macaw.Builtin.Meter, %{"reduce" => "max", "max" => 300}, %{"value" => "ms"}},
          {Macaw.Builtin.Feed, %{"limit" => 1000}, %{"t" => "seen", "title" => "host"}},
          {Macaw.Builtin.Record, %{"identity" => "h500"}, %{"t" => "seen"}},
          {Macaw.Builtin.StatusGrid, %{}, %{"name" => "host", "status" => "host"}}
        ] do
      opts = [settings: settings, bindings: %{"rows" => binding}, deliveries: %{"rows" => packed}]
      opts = if module == Macaw.Builtin.Record, do: record_schema(opts), else: opts
      assigns = Renders.assigns(module, opts)
      render = fn -> module.render(:content, assigns) |> Phoenix.HTML.safe_to_string() end

      {html, maps} = Calls.count({Macaw.Data.Table, :rows, :_}, render)
      {_html, one} = Calls.count({Macaw.Data.Table, :row, :_}, render)
      {_html, packs} = Calls.count({Macaw.Data.Table, :from, :_}, render)

      assert maps == 0 and one == 0, "#{inspect(module)} built row maps"
      assert packs == 0, "#{inspect(module)} packed again"
      refute html =~ "data-mw-drawn", "#{inspect(module)}: #{String.slice(html, 0, 200)}"

      if module == Macaw.Builtin.Record do
        {_html, gathered} = Calls.count({Macaw.Data.Table, :rows_at, :_}, render)
        assert gathered == 1 and html =~ "<dd>h500</dd>"
      end
    end
  end

  @tag verifies: "stat-count-packed"
  test "a count over 100,000 packed rows counts the present values, listing none of them" do
    values = for i <- 1..100_000, do: if(rem(i, 10) == 0, do: nil, else: i * 1.0)
    packed = Delivery.new!(Macaw.Data.Table.new!([{"ms", :number, values}]))
    opts = [bindings: %{"rows" => %{"value" => "ms"}}, deliveries: %{"rows" => packed}]
    context = Renders.assigns(Macaw.Builtin.Stat, opts).context
    count = fn -> Macaw.Builtin.Reading.value(packed, context, "count") end

    {words, answer} = Work.words(count)
    assert answer == Macaw.Data.Ops.aggregate(Enum.reject(values, &is_nil/1), "count")
    assert answer == {:ok, 90_000}
    # Measured 2026-11-18: 748,403 words listing the column's values; 254 counting them.
    assert words <= 2_000, "a count of 100,000 rows allocated #{words} words"

    {reductions, _answer} = Work.reductions(count)
    # Measured 2026-11-18: 1,338,614 reductions listing them, 12,807 counting them; the
    # bound is about twice it.
    assert reductions <= 26_000, "a count of 100,000 rows cost #{reductions} reductions"
  end

  # The record finds a row by identity through its schema's identity field.
  defp record_schema(opts) do
    schema =
      Schema.new!(%{
        "host" => %{type: :category, identity: true},
        "ms" => %{type: :number},
        "seen" => %{type: :time}
      })

    Keyword.put(opts, :schemas, %{"rows" => schema})
  end

  @tag verifies: ["builtins-packed-reads", "builtins-per-render"]
  test "every built-in renders the bytes it did reading row maps, over the pinned corpus" do
    pinned = Renders.pinned()
    now = Renders.digests()

    assert Enum.map(now, &elem(&1, 0)) == Enum.map(pinned, &elem(&1, 0))

    differ = for {{name, a}, {name, b}} <- Enum.zip(pinned, now), a != b, do: name
    assert differ == [], "#{length(differ)} renders differ: #{inspect(Enum.take(differ, 10))}"
  end

  @tag verifies: "table-ordered-delivery"
  test "a fetched 1,000-row table already in its order renders unsorted, at a bounded cost" do
    assigns = Renders.assigns(Table, Renders.thousand_fetched(true, mode: :live))
    run = fn -> Table.render(:content, assigns) |> Phoenix.HTML.Safe.to_iodata() end

    {_io, sorts} = Calls.count({Enum, :sort_by, :_}, run)
    assert sorts == 0, "a delivery in the table's order was sorted again"

    {reductions, _} = Work.reductions(run)
    {words, _} = Work.words(run)

    # Measured 2026-11-18: 299,387 reductions and 348,225 words, where sorting the row maps
    # again cost 320,821 and 414,843, and the rows as the source gave them, packed by the
    # render, 397,306 and 531,524 (#381); each bound about 1.05 and 1.09 times it.
    assert reductions <= 315_000, "1,000 ordered rows cost #{reductions} reductions"
    assert words <= 380_000, "1,000 ordered rows allocated #{words} words"
  end

  @tag verifies: "table-ordered-delivery"
  test "a capped delivery, one in no order or a category the schema orders is sorted, the same bytes" do
    fetched = Renders.thousand_fetched(true, mode: :live)
    %Delivery{} = ordered = fetched[:deliveries]["rows"]
    capped = %{ordered | served: %{ordered.served | capped: true}}
    unordered = %{ordered | served: %{ordered.served | ordered: nil}}

    assert {html, 0} = sorts(Keyword.put(fetched, :deliveries, %{"rows" => ordered}))
    assert {^html, 1} = sorts(Keyword.put(fetched, :deliveries, %{"rows" => capped}))
    assert {^html, 1} = sorts(Keyword.put(fetched, :deliveries, %{"rows" => unordered}))

    # By host, a category: with no declared order its spelling is the source's order too.
    by_host = Renders.thousand_fetched(true, mode: :live, settings: %{"sort" => "host"})
    hosts = Enum.sort_by(Renders.thousand_rows(), & &1["host"])

    rows =
      Macaw.Data.Table.from!(hosts,
        types: %{"host" => :category, "ms" => :number, "seen" => :time}
      )

    delivery = Delivery.new!(rows, served: [ordered: :source])
    schema = fn values -> Schema.new!(%{"host" => Map.merge(%{type: :category}, values)}) end

    opts = Keyword.put(by_host, :deliveries, %{"rows" => delivery})
    plain = Keyword.put(opts, :schemas, %{"rows" => schema.(%{})})
    declared = Keyword.put(opts, :schemas, %{"rows" => schema.(%{values: ["h2", "h1"]})})

    assert {skipped, 0} = sorts(plain)
    assert {sorted, 1} = sorts(declared)
    assert sorted == skipped

    unordered = %{delivery | served: %{delivery.served | ordered: nil}}
    assert {^skipped, 1} = sorts(Keyword.put(plain, :deliveries, %{"rows" => unordered}))
  end

  # The table's render from `opts` and how many sorts it ran, its assigns built first.
  defp sorts(opts) do
    assigns = Renders.assigns(Table, opts)

    Calls.count({Enum, :sort_by, :_}, fn ->
      Table.render(:content, assigns) |> Phoenix.HTML.safe_to_string()
    end)
  end
end
