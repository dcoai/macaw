defmodule Macaw.Test.Renders do
  @moduledoc """
  A corpus of built-in renders, each named, for the tests that hold a render's bytes while
  its code changes (#382): every case renders through the component's public `render/2`
  from assigns the component kit would build, and its bytes are pinned by digest in
  `test/fixtures/renders.digests`, written from the code before the change.

  `digests/0` answers the corpus's current digests; `write!/0` rewrites the pinned file
  from them, run only on the code the pin is to hold (`MIX_ENV=test mix run -e
  "Macaw.Test.Renders.write!()"`).
  """

  alias Macaw.Builtin.Table
  alias Macaw.Component
  alias Macaw.Component.{Assigns, Context}
  alias Macaw.Data.{Delivery, Schema}

  @now ~U[2026-10-28 12:00:00Z]

  # A height that shows 1,000 rows at 32 px a row, so a live table draws every one of
  # them rather than a range (#440).
  @tall {600, 32_000}
  @file_path Path.expand("../fixtures/renders.digests", __DIR__)

  @doc "The pinned file's path."
  def path, do: @file_path

  @doc "One render of `module`'s `:content` as a binary, from `opts`."
  def render(module, opts),
    do:
      module.render(:content, assigns(module, opts))
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()

  @doc "The assigns `render/2` renders `module` from: settings, context, deliveries and what it prepares."
  def assigns(module, opts) do
    {:ok, settings} = Component.settings(module, Keyword.get(opts, :settings, %{}))
    {:ok, declarations} = Component.declarations(module, settings)

    {:ok, context} =
      Context.new(
        [
          mode: Keyword.get(opts, :mode, :socketless),
          instance: Keyword.get(opts, :instance, "t1"),
          size: Keyword.get(opts, :size, {600, 320}),
          now: @now,
          bindings: Keyword.get(opts, :bindings, %{}),
          schemas: Keyword.get(opts, :schemas, %{}),
          link: Keyword.get(opts, :link)
        ] ++ Keyword.take(opts, [:selection])
      )

    # Prepared as a host prepares a placement (#411), so the corpus holds the bytes a
    # render with its prepared data writes.
    {:ok, prepared} = Component.prepare(module, settings, context)

    {:ok, assigns} =
      Assigns.new(
        context: context,
        settings: settings,
        declarations: declarations,
        drawn: Keyword.get(opts, :drawn, :live),
        deliveries: Keyword.fetch!(opts, :deliveries),
        value: nil,
        prepared: prepared
      )

    assigns
  end

  @rows [
    %{"host" => "b", "ms" => 30, "seen" => ~U[2026-10-28 10:00:00Z]},
    %{"host" => "a", "ms" => nil, "seen" => ~U[2026-10-28 11:00:00.123456Z]},
    %{"host" => "c", "ms" => 10, "seen" => nil},
    %{"host" => ~s(<x & "y" 'z'>), "ms" => 10, "seen" => ~U[2026-10-28 09:00:00Z]},
    %{"host" => "ünï ☃", "ms" => 2.5, "seen" => ~U[2026-10-28 08:00:00Z]}
  ]
  @types %{"host" => :category, "ms" => :number, "seen" => :time}

  # Values of every kind a cell spells, in rows given as maps.
  @odd [
    %{
      "id" => 7,
      "on" => true,
      "at" => ~D[2026-10-28],
      "p" => {1.5, -2},
      "n" => ~N[2026-10-28 01:02:03]
    },
    %{"id" => 3, "on" => false, "at" => ~D[2026-10-27], "p" => {0, 0}, "n" => nil},
    %{"id" => nil, "on" => nil, "at" => nil, "p" => nil, "n" => ~N[2026-10-27 01:02:03]}
  ]

  defp deliveries do
    [
      {"maps", Delivery.new!(@rows, types: @types)},
      {"packed", Delivery.new!(Macaw.Data.Table.from!(@rows, types: @types))},
      {"tuples",
       Delivery.new!(Enum.map(@rows, &{&1["host"], &1["ms"], &1["seen"]}),
         names: ["host", "ms", "seen"],
         types: @types
       )},
      {"odd", Delivery.new!(@odd)},
      {"empty", Delivery.new!([], types: @types)}
    ]
  end

  @schema Schema.new!(%{
            "host" => %{type: :category, label: "Host <name>"},
            "ms" => %{type: :number, quantity: :duration, label: "Request time", unit: "s"},
            "seen" => %{type: :time}
          })

  defp settings do
    [
      %{},
      %{"identity" => "host"},
      %{"identity" => "ms"},
      %{"identity" => "seen"},
      %{"identity" => "id"},
      %{"identity" => "on"},
      %{"identity" => "at"},
      %{"identity" => "p"},
      %{"sort" => "ms"},
      %{"sort" => "ms", "order" => "desc", "identity" => "host"},
      %{"sort" => "seen", "order" => "desc"},
      %{"sort" => "host", "caption" => ~s(Hosts <&> "q")},
      %{"sort" => "id", "identity" => "id", "order" => "desc"},
      %{"sort" => "n"},
      %{"sort" => "nope", "identity" => "nope"}
    ]
  end

  defp contexts do
    link = fn event -> "/sorted?e=" <> URI.encode_www_form(inspect(event)) end

    [
      {"socketless", []},
      {"live", [mode: :live]},
      {"neutral", [mode: :neutral]},
      {"print", [mode: :print]},
      {"linked", [link: link]},
      {"bound",
       [
         mode: :live,
         bindings: %{"rows" => %{"columns" => ["seen", "host"]}},
         schemas: %{"rows" => @schema}
       ]}
    ]
  end

  @doc "The table's cases: `{name, fun}`, each fun answering its render."
  def table_cases do
    for {dname, delivery} <- deliveries(),
        {settings, s} <- Enum.with_index(settings()),
        {cname, context} <- contexts(),
        drawn <- [:live, :capped] do
      opts = [settings: settings, drawn: drawn, deliveries: %{"rows" => delivery}] ++ context
      {"table/#{dname}/s#{s}/#{cname}/#{drawn}", fn -> render(Table, opts) end}
    end ++
      for drawn <- [:loading, :stale, :no_data, :crashed, :down, :invalid] do
        delivery = Delivery.new!(@rows, types: @types)
        opts = [drawn: drawn, deliveries: %{"rows" => delivery}]
        {"table/drawn/#{drawn}", fn -> render(Table, opts) end}
      end ++
      [
        {"table/1000/live", fn -> render(Table, thousand(mode: :live)) end},
        {"table/1000/sorted", fn -> render(Table, thousand(settings: %{"sort" => "ms"})) end},
        {"table/1000/plain", fn -> render(Table, thousand(settings: %{"identity" => ""})) end},
        {"table/1000/fetched", fn -> render(Table, thousand_fetched(false, mode: :live)) end},
        {"table/1000/fetched-packed",
         fn -> render(Table, thousand_fetched(true, mode: :live)) end}
      ] ++ ordered_cases() ++ range_cases()
  end

  # Deliveries already in the table's sort order, as a source or the runtime served them,
  # capped or not: the table's render of each is what sorting them again draws.
  defp ordered_cases do
    sorted = fn rows, field, dir ->
      {present, missing} = Enum.split_with(rows, &(&1[field] != nil))
      Enum.sort_by(present, &key(&1[field]), dir) ++ missing
    end

    for {field, dir} <- [{"ms", :desc}, {"ms", :asc}, {"seen", :desc}, {"host", :asc}],
        ordered <- [:source, :runtime, :sample],
        capped <- [false, true],
        {dname, rows} <- [{"rows", @rows}, {"1000", thousand_rows()}] do
      delivery =
        Delivery.new!(sorted.(rows, field, dir),
          types: @types,
          served: [ordered: ordered, capped: capped]
        )

      settings = %{"sort" => field, "order" => Atom.to_string(dir), "identity" => "host"}
      opts = [settings: settings, deliveries: %{"rows" => delivery}, mode: :live, size: @tall]
      name = "table/ordered/#{dname}/#{field}-#{dir}/#{ordered}/capped-#{capped}"
      {name, fn -> render(Table, opts) end}
    end
  end

  # A live table's range (#440): the 1,000 rows at the corpus's height from several first
  # rows, sorted and as delivered, and the same settings in another mode, which draws all.
  defp range_cases do
    for first <- [0, 1, 500, 990, 5_000, -3],
        {sname, settings} <- [
          {"sorted", %{"identity" => "host", "sort" => "ms", "order" => "desc"}},
          {"delivered", %{"identity" => ""}}
        ],
        mode <- [:live, :socketless] do
      opts = [
        settings: Map.put(settings, "first", first),
        mode: mode,
        size: {600, 320},
        selection: [%{fields: ["host"], value: "h500"}]
      ]

      {"table/range/#{sname}/first-#{first}/#{mode}", fn -> render(Table, thousand(opts)) end}
    end
  end

  defp key(%DateTime{} = t), do: DateTime.to_unix(t, :microsecond)
  defp key(value), do: value

  # -- the other built-ins that read rows: stat, meter, feed, record, status grid --------

  @ops_types %{
    "t" => :time,
    "host" => :category,
    "v" => :number,
    "title" => :text,
    "body" => :text,
    "level" => :category,
    "state" => :category
  }

  @ops [
    %{
      "t" => ~U[2026-10-28 11:00:00Z],
      "host" => "web-2",
      "v" => 30,
      "title" => "Deploy <b>",
      "body" => "rolled & out",
      "level" => "info",
      "state" => "down"
    },
    %{
      "t" => ~U[2026-10-28 11:30:00.250Z],
      "host" => "api",
      "v" => 42.5,
      "title" => "Slow",
      "body" => nil,
      "level" => "warn",
      "state" => "up"
    },
    %{
      "t" => ~U[2026-10-28 10:00:00Z],
      "host" => "db",
      "v" => nil,
      "title" => "Backup",
      "body" => "nightly",
      "level" => nil,
      "state" => "unknown"
    },
    %{
      "t" => nil,
      "host" => "web-1",
      "v" => 130,
      "title" => ~s("quoted"),
      "body" => "",
      "level" => "err",
      "state" => "degraded"
    },
    %{
      "t" => ~U[2026-10-28 09:00:00Z],
      "host" => "cache",
      "v" => 1,
      "title" => "Évènement ☃",
      "body" => "x",
      "level" => "bogus",
      "state" => nil
    },
    %{
      "t" => ~U[2026-10-28 11:45:00Z],
      "host" => "a b/c+d",
      "v" => -7,
      "title" => "Neg",
      "body" => nil,
      "level" => "info",
      "state" => "up"
    }
  ]

  @ops_schema Schema.new!(%{
                "t" => %{type: :time, label: "When"},
                "host" => %{type: :category, identity: true, label: "Host"},
                "v" => %{type: :number, quantity: :duration, unit: "ms", label: "Latency"},
                "title" => %{type: :text},
                "body" => %{type: :text},
                "level" => %{
                  type: :category,
                  values: ["info", %{value: "warn", name: "Warning"}, "err"],
                  status: %{"info" => :info, "warn" => :warning, "err" => :bad}
                },
                "state" => %{
                  type: :category,
                  values: [%{value: "up", name: "Up"}, "degraded", "down", "unknown"],
                  status: %{"up" => :good, "degraded" => :warning, "down" => :bad}
                }
              })

  defp ops_deliveries do
    newest = Enum.sort_by(@ops, &(&1["t"] && DateTime.to_unix(&1["t"], :microsecond)), :desc)
    names = Enum.sort(Map.keys(@ops_types))

    [
      {"maps", Delivery.new!(@ops, types: @ops_types)},
      {"packed", Delivery.new!(Macaw.Data.Table.from!(@ops, types: @ops_types))},
      {"tuples",
       Delivery.new!(Enum.map(@ops, fn row -> List.to_tuple(Enum.map(names, &row[&1])) end),
         names: names,
         types: @ops_types
       )},
      {"newest", Delivery.new!(newest, types: @ops_types, served: [ordered: :source])},
      {"sample",
       Delivery.new!(newest, types: @ops_types, served: [ordered: :sample, capped: true])},
      {"empty", Delivery.new!([], types: @ops_types)}
    ]
  end

  defp ops_contexts do
    [
      {"plain", []},
      {"schema", [schemas: %{"rows" => @ops_schema}]},
      {"neutral", [mode: :neutral, schemas: %{"rows" => @ops_schema}]}
    ]
  end

  defp ops_components do
    stat = for reduce <- Macaw.Builtin.Reading.reduces(), do: %{"reduce" => reduce}

    meter =
      for reduce <- ["latest", "mean", "max", "count"],
          range <- [
            %{"max" => 200},
            %{"min" => -10, "max" => 100, "low" => 10, "high" => 50, "optimum" => 5}
          ],
          do: Map.put(range, "reduce", reduce)

    [
      {"stat", Macaw.Builtin.Stat,
       stat ++
         [
           %{"reduce" => "mean", "digits" => "2"},
           %{"reduce" => "sum", "format" => ",.1f", "label" => "Total <ms>"}
         ], [%{"rows" => %{"value" => "v", "t" => "t"}}, %{"rows" => %{"value" => "v"}}]},
      {"meter", Macaw.Builtin.Meter, meter, [%{"rows" => %{"value" => "v", "t" => "t"}}]},
      {"feed", Macaw.Builtin.Feed,
       [%{}, %{"limit" => 3, "label" => "Events & more"}, %{"limit" => 1}],
       [
         %{"rows" => %{"t" => "t", "title" => "title", "body" => "body", "level" => "level"}},
         %{"rows" => %{"t" => "t", "title" => "host"}}
       ]},
      {"record", Macaw.Builtin.Record,
       [
         %{},
         %{"pick" => "last", "label" => "One <row>"},
         %{"identity" => "api"},
         %{"identity" => "a b/c+d"},
         %{"identity" => "nope"}
       ],
       [
         %{"rows" => %{"t" => "t"}},
         %{"rows" => %{"t" => "t", "fields" => ["host", "v", "t", "level"]}},
         %{}
       ]},
      {"status_grid", Macaw.Builtin.StatusGrid, [%{}, %{"label" => "Hosts <all>"}],
       [
         %{"rows" => %{"name" => "host", "status" => "state", "detail" => "v"}},
         %{"rows" => %{"name" => "host", "status" => "level"}}
       ]}
    ]
  end

  @doc "The other row-reading built-ins' cases, as `table_cases/0`'s."
  def builtin_cases do
    for {cname, module, settings, bindings} <- ops_components(),
        {dname, delivery} <- ops_deliveries(),
        {settings, s} <- Enum.with_index(settings),
        {binding, b} <- Enum.with_index(bindings),
        {xname, context} <- ops_contexts(),
        drawn <- [:live, :capped, :stale] do
      opts =
        [settings: settings, drawn: drawn, bindings: binding, deliveries: %{"rows" => delivery}] ++
          context

      {"#{cname}/#{dname}/s#{s}/b#{b}/#{xname}/#{drawn}", fn -> render(module, opts) end}
    end ++ thousand_builtins() ++ thousand_with_schema()
  end

  # Each of the other built-ins over the 1,000 rows.
  defp thousand_builtins do
    rows =
      for {row, i} <- Enum.with_index(thousand_rows()),
          do: Map.merge(row, %{"state" => Enum.at(["up", "down", nil], rem(i, 3))})

    types = Map.put(@types, "state", :category)
    delivery = Delivery.new!(rows, types: types)

    [
      {"stat", Macaw.Builtin.Stat, %{"reduce" => "mean"}, %{"value" => "ms"}},
      {"meter", Macaw.Builtin.Meter, %{"reduce" => "max", "max" => 300}, %{"value" => "ms"}},
      {"feed", Macaw.Builtin.Feed, %{"limit" => 1000}, %{"t" => "seen", "title" => "host"}},
      {"record", Macaw.Builtin.Record, %{"pick" => "last"}, %{"t" => "seen"}},
      {"status_grid", Macaw.Builtin.StatusGrid, %{},
       %{"name" => "host", "status" => "state", "detail" => "ms"}}
    ]
    |> Enum.map(fn {name, module, settings, binding} ->
      opts = [
        settings: settings,
        bindings: %{"rows" => binding},
        deliveries: %{"rows" => delivery}
      ]

      {"#{name}/1000", fn -> render(module, opts) end}
    end)
  end

  @tiles_schema Schema.new!(%{
                  "host" => %{type: :category, identity: true, label: "Host"},
                  "seen" => %{type: :time},
                  "ms" => %{type: :number, unit: "ms"},
                  "state" => %{
                    type: :category,
                    values: [%{value: "up", name: "Up"}, %{value: "down", name: "Down"}, "x"],
                    status: %{"up" => :good, "down" => :bad, "x" => "Not A Class"}
                  }
                })

  # The status grid and the feed over 1,000 rows with a schema (#408): the status's roles
  # and display names, a word that spells no class, the detail's unit, and the names
  # delivered in their order and out of it.
  defp thousand_with_schema do
    types = Map.put(@types, "state", :category)

    rows =
      for {row, i} <- Enum.with_index(thousand_rows()),
          do: Map.merge(row, %{"state" => Enum.at(["up", "down", "x", "y", nil], rem(i, 5))})

    in_order = Enum.sort_by(rows, & &1["host"])

    for {dname, rows} <- [{"delivered", rows}, {"by-name", in_order}],
        {name, module, settings, binding} <- [
          {"status_grid", Macaw.Builtin.StatusGrid, %{"label" => "Hosts"},
           %{"name" => "host", "status" => "state", "detail" => "ms"}},
          {"feed", Macaw.Builtin.Feed, %{"limit" => 1000},
           %{"t" => "seen", "title" => "host", "body" => "ms", "level" => "state"}}
        ] do
      opts = [
        settings: settings,
        bindings: %{"rows" => binding},
        schemas: %{"rows" => @tiles_schema},
        deliveries: %{"rows" => Delivery.new!(rows, types: types)}
      ]

      {"#{name}/1000/schema/#{dname}", fn -> render(module, opts) end}
    end
  end

  @doc "The 1,000-row table's rows, as maps: a host each, `ms` nil every seventh row."
  def thousand_rows do
    for i <- 1..1000 do
      host = if rem(i, 97) == 0, do: ~s(h<#{i}>&"x"), else: "h#{i}"
      ms = if rem(i, 7) == 0, do: nil, else: rem(i * 7919, 1000) / 4
      %{"host" => host, "ms" => ms, "seen" => DateTime.add(@now, -i, :second)}
    end
  end

  @doc "The 1,000-row table's render options, `overrides` over its own: tall enough to show every row."
  def thousand(overrides \\ []) do
    delivery = Delivery.new!(thousand_rows(), types: @types)

    Keyword.merge(
      [
        settings: %{"identity" => "host", "sort" => "ms", "order" => "desc"},
        deliveries: %{"rows" => delivery},
        size: @tall
      ],
      overrides
    )
  end

  # -- whole surfaces, fetched and rendered: what a delivery is at fetch reaches every cell

  @surface_schema Schema.new!(%{
                    "t" => %{type: :time, label: "When"},
                    "host" => %{type: :category, identity: true, label: "Host"},
                    "v" => %{type: :number, quantity: :duration, unit: "ms", label: "Latency"},
                    "state" => %{
                      type: :category,
                      values: [%{value: "up", name: "Up"}, "degraded", "down"],
                      status: %{"up" => :good, "degraded" => :warning, "down" => :bad}
                    }
                  })

  defp surface_rows do
    for i <- 0..39 do
      %{
        "t" => DateTime.add(@now, -rem(i * 17, 40) * 60, :second),
        "host" => if(rem(i, 13) == 5, do: ~s(h<#{i}>), else: "h#{i}"),
        "v" => if(rem(i, 9) == 4, do: nil, else: rem(i * 37, 40) * 1.5),
        "state" => Enum.at(["up", "degraded", "down", nil], rem(i, 4))
      }
    end
  end

  defp surface_cells do
    [
      %{
        name: "by_v",
        component: "macaw.table",
        source: "ops",
        settings: %{"sort" => "v", "order" => "desc", "identity" => "host"}
      },
      %{
        name: "by_t",
        component: "macaw.table",
        source: "ops",
        settings: %{"sort" => "t", "order" => "asc"}
      },
      %{name: "plain", component: "macaw.table", source: "ops"},
      %{
        name: "mean",
        component: "macaw.stat",
        source: "ops",
        settings: %{"reduce" => "mean"},
        fields: %{"value" => "v"}
      },
      %{
        name: "latest",
        component: "macaw.stat",
        source: "ops",
        settings: %{"reduce" => "latest"},
        fields: %{"value" => "v", "t" => "t"}
      },
      %{
        name: "gauge",
        component: "macaw.meter",
        source: "ops",
        settings: %{"reduce" => "max", "max" => 100, "high" => 50},
        fields: %{"value" => "v", "t" => "t"}
      },
      %{
        name: "feed",
        component: "macaw.feed",
        source: "ops",
        settings: %{"limit" => 5},
        fields: %{"t" => "t", "title" => "host", "level" => "state"}
      },
      %{
        name: "one",
        component: "macaw.record",
        source: "ops",
        settings: %{"identity" => "h7"},
        fields: %{"t" => "t"}
      },
      %{
        name: "grid",
        component: "macaw.status_grid",
        source: "ops",
        fields: %{"name" => "host", "status" => "state", "detail" => "v"}
      }
    ]
  end

  @doc "Whole surfaces of every row-reading built-in, fetched and rendered, as `table_cases/0`'s."
  def surface_cases do
    registry = Macaw.Registry.new!([Macaw.Builtin])
    {:ok, surface} = Macaw.Surface.new(name: "ops", cells: surface_cells())

    for supports <- [[], [:budget], [:order, :budget]],
        ceiling <- [1_000, 6],
        mode <- [:socketless, :live] do
      source = %Macaw.Test.Rows{rows: surface_rows(), schema: @surface_schema, supports: supports}
      sources = %{"ops" => {source, nil}}

      {"surface/#{Enum.join(supports, "+")}/c#{ceiling}/#{mode}",
       fn ->
         {:ok, validated} = Macaw.Surface.validate(surface, registry, sources)

         validated
         |> Macaw.Surface.render(sources: sources, now: @now, ceiling: ceiling, mode: mode)
         |> Phoenix.HTML.safe_to_string()
       end}
    end
  end

  @doc """
  The 1,000-row table's render options as a fetch hands them over: its rows in the order
  the table asks for (`ms` descending, nil last), as the runtime orders them, packed into
  a table when `packed` (as `Macaw.Surface.fetch/2` packs them since #381) or the rows as
  the source gave them.
  """
  def thousand_fetched(packed, overrides \\ []) do
    {present, missing} = Enum.split_with(thousand_rows(), &(&1["ms"] != nil))
    rows = Enum.sort_by(present, & &1["ms"], :desc) ++ missing
    rows = if packed, do: Macaw.Data.Table.from!(rows, types: @types), else: rows
    delivery = Delivery.new!(rows, types: @types, served: [ordered: :runtime])
    thousand(Keyword.merge([deliveries: %{"rows" => delivery}], overrides))
  end

  @doc "Every case of the corpus with its digest, in order."
  def digests do
    for {name, fun} <- table_cases() ++ builtin_cases() ++ surface_cases(),
        do: {name, digest(fun.())}
  end

  @doc "A render's digest: SHA-256, lower-case hex."
  def digest(html), do: :crypto.hash(:sha256, html) |> Base.encode16(case: :lower)

  @doc "The pinned digests, read from `path/0`."
  def pinned do
    for line <- @file_path |> File.read!() |> String.split("\n", trim: true),
        not String.starts_with?(line, "#") do
      [name, digest] = String.split(line, " ")
      {name, digest}
    end
  end

  @doc "Rewrites `path/0` from the corpus as the code now renders it."
  def write!(header \\ "") do
    lines = for {name, digest} <- digests(), do: "#{name} #{digest}\n"
    File.mkdir_p!(Path.dirname(@file_path))
    File.write!(@file_path, [header, lines])
  end
end
