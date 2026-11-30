defmodule Macaw.Definition.StaticTest do
  @moduledoc """
  A static source's map and JSON forms (spec/15 §3), moved from macaw_data (#480, #484):
  the tests it held, unchanged in what they assert.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.Data.{Delivery, Schema, Source, Table}
  alias Macaw.Data.Source.{Description, Request, Signal, Static}
  alias Macaw.Definition.Static, as: Form

  @now ~U[2026-11-16 00:00:00Z]

  @signal Signal.new!(:sine, [:t, :v], tick: 40)

  # A source's own answer, captured, as a printout would take it.
  defp answer(source, fields) do
    {:ok, description} = Source.describe(source, nil)
    request = Request.new!(Keyword.put_new(fields, :now, @now))
    {:ok, delivery} = Source.fetch(source, description, request)
    {delivery, description, request}
  end

  defp captured_signal do
    {delivery, description, _request} = answer(@signal, window: [3, 30])
    Static.capture!(delivery, description)
  end

  # The drawn state macaw's fetch picks from an answer (macaw_component 02 §2).
  defp drawn(%Delivery{served: %{stale: true}}), do: :stale
  defp drawn(%Delivery{served: %{capped: true}}), do: :capped
  defp drawn(%Delivery{}), do: :live

  defp fetched(static, fields \\ []) do
    Source.fetch(static, static.description, Request.new!(Keyword.put_new(fields, :now, @now)))
  end

  # A delivery as a source answers one: rows of a window field `t`, a value and a category,
  # as rows or a table, and every served fact a source may state.
  defp delivery_gen do
    gen all(
          ts <- uniq_list_of(integer(0..200), max_length: 12),
          values <- list_of(one_of([float(), integer(), constant(nil)]), length: length(ts)),
          hosts <- list_of(member_of(["a", "b"]), length: length(ts)),
          table? <- boolean(),
          pad <- integer(0..5),
          resolution <- one_of([constant(nil), positive_integer(), constant(:minute)]),
          capped <- boolean(),
          stale <- boolean(),
          reduced <- member_of([nil, :source, :source_with]),
          ordered <- member_of([nil, :source]),
          note <- one_of([constant(nil), string(:printable, max_length: 8)]),
          complete_until <- one_of([constant(nil), integer(0..200)]),
          as_of <- one_of([constant(nil), constant(~U[2026-11-01 12:00:00.250Z])]),
          origin? <- boolean()
        ) do
      ts = Enum.sort(ts)

      rows =
        [ts, values, hosts]
        |> Enum.zip()
        |> Enum.map(fn {t, v, h} -> %{"t" => t, "v" => v, "host" => h} end)

      window =
        case ts do
          [] -> nil
          _ -> [Enum.min(ts) - pad, Enum.max(ts) + pad]
        end

      {reduced_by, reduced_with} =
        case reduced do
          :source_with -> {:source, {"m4", 50}}
          other -> {other, nil}
        end

      served = [
        window: window,
        resolution: resolution,
        capped: capped,
        stale: stale,
        reduced_by: reduced_by,
        reduced_with: reduced_with,
        ordered: ordered,
        params: %{"unit" => "s"},
        note: note,
        complete_until: complete_until
      ]

      origin = if origin?, do: %{source: "metrics", request: "d1g35t", as_of: as_of}

      rows =
        if table?,
          do:
            Table.new!([
              {"host", :category, Enum.map(rows, & &1["host"])},
              {"t", :number, Enum.map(rows, & &1["t"])},
              {"v", :number, Enum.map(rows, & &1["v"])}
            ]),
          else: rows

      Delivery.new!(rows, served: served, origin: origin, schema: Schema.version(schema()))
    end
  end

  defp schema do
    Schema.new!(%{
      "t" => %{type: :number, window: true},
      "v" => %{type: :number},
      "host" => %{type: :category}
    })
  end

  defp description do
    Description.new!(
      schema: schema(),
      params: %{"unit" => %{type: :text, default: "s"}},
      supports: [:window, :budget]
    )
  end

  @tag verifies: "definition-static-forms"
  property "for generated deliveries, the map and JSON forms round-trip, served facts included" do
    check all(delivery <- delivery_gen()) do
      static = Static.capture!(delivery, description())
      {:ok, map} = Form.to_map(static)
      {:ok, json} = Form.to_json(static)

      for {:ok, read} <- [Form.from_map(map), Form.from_json(json)] do
        assert Form.to_map(read) == {:ok, map}
        assert read.description == static.description
        assert read.delivery.served == delivery.served
        assert read.delivery.origin == delivery.origin
        assert read.delivery.schema == delivery.schema
        assert {:ok, again} = fetched(read)
        assert Table.equal?(again.rows, Static.judge(delivery, schema()) |> elem(1))
        assert drawn(again) == drawn(delivery)
      end
    end
  end

  @tag verifies: "definition-static-forms"
  test "every kind of value has a form: times of each kind, points, durations, parameters" do
    rows = [
      %{
        utc: ~U[2026-11-16 00:00:00.123456Z],
        naive: ~N[2026-11-16 01:02:03],
        day: ~D[2026-11-16],
        at: {12.5, 41.9},
        word: "$dollar",
        any: %{"$key" => [1, "two"], k: :atom}
      }
    ]

    table =
      Table.new!([
        {"naive", :time, [~N[2026-11-16 01:02:03]]},
        {"day", :time, [~D[2026-11-16]]},
        {"utc", :time, [~U[2026-11-16 00:00:00.123456Z]]},
        {"at", :point, [{12.5, 41.9}]},
        {"any", :text, [%{"$key" => [1, "two"]}]}
      ])

    schema = %{
      naive: %{type: :time, window: true},
      day: %{type: :time},
      utc: %{type: :time},
      at: %{type: :point},
      any: %{type: :text}
    }

    params = %{
      "since" => %{type: :time, default: ~U[2026-01-01 00:00:00Z], doc: "from"},
      "level" => %{type: :category, values: ["info", "warn"], bindable: true},
      "limit" => %{type: :number, default: nil},
      "span" => %{type: :term, default: Duration.new!(minute: 5)}
    }

    for static <- [
          Static.new!(rows, params: params),
          Static.new!(table,
            schema: schema,
            lateness: Duration.new!(minute: 5),
            chunk_span: Duration.new!(hour: 2)
          )
        ] do
      {:ok, map} = Form.to_map(static)
      {:ok, json} = Form.to_json(static)
      assert {:ok, read} = Form.from_json(json)
      assert Form.to_map(read) == {:ok, map}
      assert read.description == static.description
    end

    {:ok, json} = Form.to_json(Static.new!(table, schema: schema))
    assert Table.equal?(Form.from_json!(json).delivery.rows, table)

    # A key that starts with $ is written with a second, and read back as it was.
    {:ok, map} = Form.to_map(Static.new!(rows, params: params))

    assert [_, "text", [%{"$$key" => [1, "two"], "k" => "atom"}]] =
             Enum.find(map["delivery"]["columns"], &(hd(&1) == "any"))
  end

  @tag verifies: "definition-static-forms"
  test "a parameter of a document type or with legal_for names open atoms, and has no form" do
    static =
      Static.new!([%{t: 1}],
        params: %{
          "doc" => %{type: {:document, :options}, default: nil},
          "agg" => %{type: :category, legal_for: {:slot, "f", :values}}
        }
      )

    assert Form.to_map(static) ==
             {:error,
              [
                {[:description, :params, "agg", :legal_for], {:type, :term}},
                {[:description, :params, "doc", :type], {:type, :term}}
              ]}
  end

  @tag verifies: "definition-static-forms"
  test "a value with no form is to_map's fault by path, and nothing is encoded" do
    zoned =
      DateTime.shift_zone!(~U[2026-11-16 00:00:00Z], "Etc/UTC")
      |> Map.put(:time_zone, "Europe/Paris")

    static =
      Static.new!([%{t: 1, x: {1, 2, 3}, s: <<255>>}],
        schema: %{t: %{type: :number}, x: %{type: :text}, s: %{type: :text}}
      )

    assert Form.to_map(static) ==
             {:error,
              [
                {[:delivery, :rows, "s", 0], {:type, :term}},
                {[:delivery, :rows, "x", 0], {:type, :term}}
              ]}

    {delivery, description, _request} = answer(@signal, window: [3, 30])
    stamped = %{delivery | origin: %{source: "s", request: "r", as_of: zoned}}

    assert Form.to_json(Static.capture!(stamped, description)) ==
             {:error, [{[:delivery, :origin, :as_of], {:type, :term}}]}
  end

  @tag verifies: "definition-static-forms"
  test "a form of the wrong shape answers its faults; the readers' twins raise them" do
    {:ok, map} = Form.to_map(captured_signal())

    assert Form.from_map(Map.delete(map, "captured")) == {:error, [{["captured"], :required}]}
    assert Form.from_map(Map.put(map, "extra", 1)) == {:error, [{["extra"], :unknown_key}]}

    assert Form.from_map(Map.put(map, "captured", "yes")) ==
             {:error, [{["captured"], {:type, :boolean}}]}

    supporting = put_in(map, ["description", "supports"], ["window"])
    assert Form.from_map(supporting) == {:error, [{[:description, :supports], :static}]}

    tagged = put_in(map, ["delivery", "served", "note"], %{"$nope" => 1})

    assert Form.from_map(tagged) ==
             {:error, [{[:delivery, :served, :note], {:unknown_tag, "$nope"}}]}

    assert Form.format_error({[:delivery, :served, :note], {:unknown_tag, "$nope"}}) ==
             ~s(delivery.served.note: is a tag "$nope" the form does not read)

    # A reason the kernel's gates give reads in the kernel's words (`Macaw.Layers.Words`).
    assert Form.format_error({[], {:limit, :bytes, 10, 12}}) ==
             "static source: is 12 bytes; the limit bytes is 10"

    worded = put_in(map, ["delivery", "served", "reduced_by"], "feed")

    assert Form.from_map(worded) ==
             {:error,
              [{[:delivery, :served, :reduced_by], {:enum, [:runtime, :sample, :source]}}]}

    typed = put_in(map, ["delivery", "columns"], [["t", "number", ["x"]]])
    assert {:error, [{[:delivery, :rows | _], {:type, :number}} | _]} = Form.from_map(typed)

    assert Form.from_json(~s({"$version": 9})) == {:error, [{[], {:newer_schema, 9, 1}}]}
    assert {:error, [{[:limits | _], _} | _]} = Form.from_map(map, limits: [items: -1])

    assert {:error, [{["delivery"], {:limit, :items, 3, 4}} | _]} =
             Form.from_map(map, limits: [items: 3])

    assert Form.from_map(map, nope: 1) == {:error, [{[:nope], :unknown_key}]}

    assert_raise ArgumentError, ~r/not a static source: description.supports/, fn ->
      Form.from_map!(supporting)
    end

    assert %Static{} = Form.from_json!(elem(Form.to_json(captured_signal()), 1))
    assert_raise ArgumentError, fn -> Form.from_json!("[1") end
  end
end
