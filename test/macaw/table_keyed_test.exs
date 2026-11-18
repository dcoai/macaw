defmodule Macaw.TableKeyedTest do
  # The table answers its rows as keyed parts whose flattened HTML is the table's bytes
  # in every mode (spec/05 §6.1, #434, #438).
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.Builtin.Table
  alias Macaw.Builtin.Table.Rows
  alias Macaw.Data.Delivery
  alias Macaw.Test.{KeyedPlacement, Renders, TableReference}

  @types %{"host" => :category, "ms" => :number, "seen" => :time}
  @fields ["host", "ms", "seen"]
  @t0 ~U[2026-10-28 12:00:00Z]

  # The table's render and the reference's, from the same assigns.
  defp html(module, opts),
    do: module.render(:content, Renders.assigns(Table, opts)) |> to_binary()

  defp to_binary(safe), do: safe |> Phoenix.HTML.Safe.to_iodata() |> IO.iodata_to_binary()

  # -- generated deliveries ------------------------------------------------------------

  # Hosts from a small set, so identities repeat, with text that needs escaping.
  defp host,
    do: one_of([constant(nil), member_of(["a", "b", "c", ~s(<x & "y">), "ünï ☃", "a b/c"])])

  defp ms, do: one_of([constant(nil), integer(-5..5), float(min: -10.0, max: 10.0)])

  defp seen,
    do:
      one_of([constant(nil), map(integer(0..20), &DateTime.add(@t0, &1 * 100_001, :microsecond))])

  defp row, do: fixed_map(%{"host" => host(), "ms" => ms(), "seen" => seen()})

  defp rows, do: list_of(row(), max_length: 25)

  defp delivery(rows, form, ordered, capped) do
    served = [ordered: ordered, capped: capped]

    case form do
      :maps -> Delivery.new!(rows, types: @types, served: served)
      :packed -> Delivery.new!(Macaw.Data.Table.from!(rows, types: @types), served: served)
    end
  end

  defp field, do: member_of(["" | @fields] ++ ["nope"])

  defp options do
    gen all(
          rows <- rows(),
          form <- member_of([:maps, :packed]),
          ordered <- member_of([nil, :source, :runtime, :sample]),
          capped <- boolean(),
          identity <- field(),
          sort <- field(),
          order <- member_of(["asc", "desc"]),
          caption <- member_of(["Table", ~s(Hosts <&> "q")]),
          mode <- member_of([:live, :socketless, :neutral, :print]),
          drawn <- member_of([:live, :capped, :stale]),
          columns <- one_of([constant(nil), list_of(member_of(@fields), min_length: 1)]),
          linked <- boolean(),
          picked <- one_of([constant(nil), host()])
        ) do
      settings = %{
        "identity" => identity,
        "sort" => sort,
        "order" => order,
        "caption" => caption
      }

      [
        settings: settings,
        drawn: drawn,
        mode: mode,
        deliveries: %{"rows" => delivery(rows, form, ordered, capped)}
      ] ++
        if(columns, do: [bindings: %{"rows" => %{"columns" => columns}}], else: []) ++
        if(linked and mode == :socketless, do: [link: &"/sorted?e=#{inspect(&1)}"], else: []) ++
        if(picked, do: [selection: [%{fields: ["host"], value: picked}]], else: [])
    end
  end

  @tag verifies: "table-keyed-rows"
  property "the keyed parts flatten to the table's render before them, in every mode" do
    check all(opts <- options(), max_runs: 400) do
      assert html(Table, opts) == html(TableReference, opts)
    end
  end

  @tag verifies: "table-keyed-rows"
  property "every row's key is unique: its identity's spelling, else its position" do
    check all(opts <- options()) do
      opts = Keyword.merge(opts, drawn: :live)

      # Every generated delivery packs, so every render is keyed parts.
      assert %Rows{rows: rows} = Table.render(:content, Renders.assigns(Table, opts))
      keys = Enum.map(rows, &elem(&1, 0))
      assert length(Enum.uniq(keys)) == length(keys)
      identity = opts[:settings]["identity"]
      size = size(opts)

      # The first row drawn with an identity is keyed by its spelling; any other by its
      # position in the delivery.
      Enum.reduce(rows, MapSet.new(), fn {key, _version, markup}, seen ->
        spelled = markup |> IO.iodata_to_binary() |> id(identity)

        if spelled != nil and not MapSet.member?(seen, spelled) do
          assert key == spelled
          MapSet.put(seen, spelled)
        else
          assert is_integer(key) and key in 0..(size - 1)//1
          seen
        end
      end)
    end
  end

  defp size(opts) do
    {:ok, table} = Delivery.table(opts[:deliveries]["rows"])
    Macaw.Data.Table.size(table)
  end

  # The identity a row's id spells, decoded from its base64url, or nil for a row with none.
  defp id(html, identity) when identity in @fields do
    case Regex.run(~r/^<tr id="t1-r-([^"]*)"/, html) do
      [_, encoded] -> Base.url_decode64!(encoded, padding: false)
      nil -> nil
    end
  end

  defp id(_html, _identity), do: nil

  @tag verifies: "table-keyed-rows"
  test "the 1,000 rows are keyed by their identity, the same keys in every mode" do
    keys =
      for mode <- [:live, :socketless, :neutral, :print] do
        %Rows{rows: rows} =
          Table.render(:content, Renders.assigns(Table, Renders.thousand(mode: mode)))

        Enum.map(rows, &elem(&1, 0))
      end

    assert [hosts | _] = keys
    assert Enum.uniq(keys) == [hosts]
    assert Enum.sort(hosts) == Enum.sort(Enum.map(Renders.thousand_rows(), & &1["host"]))
  end

  @tag verifies: "table-keyed-rows"
  test "with no identity field, rows are keyed by their position in the delivery" do
    opts = Renders.thousand(settings: %{"sort" => "ms", "order" => "desc"})
    %Rows{rows: rows} = Table.render(:content, Renders.assigns(Table, opts))

    assert Enum.sort(Enum.map(rows, &elem(&1, 0))) == Enum.to_list(0..999)
  end

  @tag verifies: "table-keyed-rows"
  test "a capped or stale table's notice opens the head; rows that don't pack draw no data" do
    for drawn <- [:capped, :stale] do
      %Rows{head: head} =
        Table.render(:content, Renders.assigns(Table, Renders.thousand(drawn: drawn)))

      assert IO.iodata_to_binary(head) =~ ~r/^<[^>]*data-mw-drawn="#{drawn}"/
    end

    bad = Delivery.new!([{1, 2}])

    assert {:safe, _} =
             Table.render(:content, Renders.assigns(Table, deliveries: %{"rows" => bad}))
  end

  # -- placed keyed, as macaw_live places them ------------------------------------------

  defp thousand(rows),
    do: Renders.thousand(mode: :live, deliveries: %{"rows" => Delivery.new!(rows, types: @types)})

  defp keyed(rows), do: Table.render(:content, Renders.assigns(Table, thousand(rows)))

  defp rows_sent(diff),
    do: diff |> KeyedPlacement.sent() |> Enum.count(&String.starts_with?(&1, "<tr"))

  @tag verifies: "table-keyed-rows"
  test "placed keyed, a one-row change and an append each send that row alone" do
    rows = Renders.thousand_rows()
    {first, placed} = KeyedPlacement.render(keyed(rows), nil)
    assert rows_sent(first) == 1000

    changed = List.update_at(rows, 499, &%{&1 | "seen" => ~U[2020-01-01 00:00:00Z]})
    {diff, _} = KeyedPlacement.render(keyed(changed), placed)
    assert rows_sent(diff) == 1
    assert Enum.any?(KeyedPlacement.sent(diff), &(&1 =~ "2020-01-01T00:00:00Z"))

    appended = rows ++ [%{"host" => "h1001", "ms" => 125.0, "seen" => @t0}]
    {diff, _} = KeyedPlacement.render(keyed(appended), placed)
    assert rows_sent(diff) == 1
    assert Enum.any?(KeyedPlacement.sent(diff), &(&1 =~ "h1001"))

    # A re-sort moves rows; it draws none of them again.
    {diff, _} =
      Renders.thousand(mode: :live, settings: %{"identity" => "host", "sort" => "seen"})
      |> then(&Table.render(:content, Renders.assigns(Table, &1)))
      |> KeyedPlacement.render(placed)

    assert rows_sent(diff) == 0
  end

  # -- each row's content version, for a runtime's row memo (#439) ------------------------

  defp rendered(table, opts) do
    opts = Keyword.put(opts, :deliveries, %{"rows" => Delivery.new!(table)})
    %Rows{} = rows = Table.render(:content, Renders.assigns(Table, opts))
    rows
  end

  # Renders of one table, of it with rows appended (its chunks kept, one more after them)
  # and of it with one row changed, each in several settings, modes and selections.
  defp renders do
    gen all(
          base <- list_of(row(), min_length: 1, max_length: 25),
          extra <- list_of(row(), min_length: 1, max_length: 5),
          at <- integer(0..30),
          settings <-
            list_of(
              fixed_map(%{
                "identity" => member_of(["", "host", "ms"]),
                "sort" => member_of(["", "host", "ms", "seen"]),
                "order" => member_of(["asc", "desc"])
              }),
              min_length: 1,
              max_length: 3
            ),
          mode <- member_of([:live, :socketless, :neutral, :print]),
          picked <- one_of([constant(nil), host()])
        ) do
      table = Macaw.Data.Table.from!(base, types: @types)

      {:ok, appended} =
        Macaw.Data.Table.append(table, Macaw.Data.Table.from!(extra, types: @types))

      changed =
        case base do
          [] ->
            table

          _ ->
            base
            |> List.update_at(rem(at, length(base)), &%{&1 | "ms" => 99})
            |> then(&Macaw.Data.Table.from!(&1, types: @types))
        end

      for t <- [table, appended, changed], s <- settings do
        rendered(
          t,
          [settings: s, mode: mode] ++
            if(picked, do: [selection: [%{fields: ["host"], value: picked}]], else: [])
        )
      end
    end
  end

  @tag verifies: "table-row-versions"
  property "rows of equal scope and version have equal markup, across renders" do
    check all(renders <- renders()) do
      seen =
        for %Rows{scope: scope, rows: rows} <- renders,
            {_key, version, markup} <- rows,
            reduce: %{} do
          seen ->
            assert {_digest, place, mark} = version
            assert is_integer(place) and mark in [:selected, :muted, nil]
            html = IO.iodata_to_binary(markup)

            case seen do
              %{{^scope, ^version} => ^html} -> seen
              %{{^scope, ^version} => other} -> flunk("#{inspect(version)}: #{other} and #{html}")
              _ -> Map.put(seen, {scope, version}, html)
            end
        end

      assert is_map(seen)
    end
  end

  @tag verifies: "table-row-versions"
  test "a changed row changes its chunk's rows' versions; an append keeps the earlier chunk's" do
    rows = Renders.thousand_rows()
    opts = [mode: :live, settings: %{"identity" => "host"}]

    versions = fn %Rows{rows: rows} ->
      Map.new(rows, fn {key, version, _} -> {key, version} end)
    end

    table = Macaw.Data.Table.from!(rows, types: @types)
    before = versions.(rendered(table, opts))

    changed =
      Macaw.Data.Table.from!(List.update_at(rows, 499, &%{&1 | "ms" => 1.0}), types: @types)

    after_change = versions.(rendered(changed, opts))

    # One chunk holds all 1,000 rows, so every row's version moves with the one change.
    assert map_size(before) == 1000
    assert Enum.all?(before, fn {key, version} -> after_change[key] != version end)

    new = [%{"host" => "h1001", "ms" => 1.0, "seen" => @t0}]
    {:ok, appended} = Macaw.Data.Table.append(table, Macaw.Data.Table.from!(new, types: @types))
    after_append = versions.(rendered(appended, opts))

    assert Map.delete(after_append, "h1001") == before
    assert {digest, 0, nil} = after_append["h1001"]
    refute digest in Enum.map(Map.values(before), &elem(&1, 0))

    # The same content fetched again has the same versions.
    assert versions.(rendered(Macaw.Data.Table.from!(rows, types: @types), opts)) == before
  end

  @tag verifies: "table-row-versions"
  test "a row's version carries its place and mark; the scope, what every row shares" do
    rows = [
      %{"host" => "a", "ms" => 1, "seen" => nil},
      %{"host" => "b", "ms" => 2, "seen" => nil}
    ]

    table = Macaw.Data.Table.from!(rows, types: @types)
    picked = [selection: [%{fields: ["host"], value: "b"}]]

    %Rows{rows: [{"a", {d, 0, :muted}, _}, {"b", {d, 1, :selected}, _}], scope: scope} =
      rendered(table, [mode: :live, settings: %{"identity" => "host"}] ++ picked)

    assert scope == {"t1", true, ["host", "ms", "seen"], "host"}

    for {opts, other} <- [
          {[mode: :print, settings: %{"identity" => "host"}],
           {"t1", false, ["host", "ms", "seen"], "host"}},
          {[mode: :live, instance: "t2", settings: %{}],
           {"t2", true, ["host", "ms", "seen"], nil}},
          {[
             mode: :live,
             settings: %{"identity" => "host"},
             bindings: %{"rows" => %{"columns" => ["ms"]}}
           ], {"t1", true, ["ms"], "host"}}
        ] do
      assert %Rows{scope: ^other, rows: [{_, {^d, 0, nil}, _} | _]} = rendered(table, opts)
    end
  end
end
