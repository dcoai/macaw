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
  @file_path Path.expand("../fixtures/renders.digests", __DIR__)

  @doc "The pinned file's path."
  def path, do: @file_path

  @doc "One render of `module`'s `:content` as a binary, from `opts`."
  def render(module, opts),
    do: module.render(:content, assigns(module, opts)) |> Phoenix.HTML.safe_to_string()

  @doc "The assigns `render/2` renders `module` from: settings, context and deliveries."
  def assigns(module, opts) do
    {:ok, settings} = Component.settings(module, Keyword.get(opts, :settings, %{}))
    {:ok, declarations} = Component.declarations(module, settings)

    {:ok, context} =
      Context.new(
        mode: Keyword.get(opts, :mode, :socketless),
        instance: Keyword.get(opts, :instance, "t1"),
        size: {600, 320},
        now: @now,
        bindings: Keyword.get(opts, :bindings, %{}),
        schemas: Keyword.get(opts, :schemas, %{}),
        link: Keyword.get(opts, :link)
      )

    {:ok, assigns} =
      Assigns.new(
        context: context,
        settings: settings,
        declarations: declarations,
        drawn: Keyword.get(opts, :drawn, :live),
        deliveries: Keyword.fetch!(opts, :deliveries),
        value: nil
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
        {"table/1000/plain", fn -> render(Table, thousand(settings: %{"identity" => ""})) end}
      ]
  end

  @doc "The 1,000-row table's rows, as maps: a host each, `ms` nil every seventh row."
  def thousand_rows do
    for i <- 1..1000 do
      host = if rem(i, 97) == 0, do: ~s(h<#{i}>&"x"), else: "h#{i}"
      ms = if rem(i, 7) == 0, do: nil, else: rem(i * 7919, 1000) / 4
      %{"host" => host, "ms" => ms, "seen" => DateTime.add(@now, -i, :second)}
    end
  end

  @doc "The 1,000-row table's render options, `overrides` over its own."
  def thousand(overrides \\ []) do
    delivery = Delivery.new!(thousand_rows(), types: @types)

    Keyword.merge(
      [
        settings: %{"identity" => "host", "sort" => "ms", "order" => "desc"},
        deliveries: %{"rows" => delivery}
      ],
      overrides
    )
  end

  @doc "Every case of the corpus with its digest, in order."
  def digests do
    for {name, fun} <- table_cases(), do: {name, digest(fun.())}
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
