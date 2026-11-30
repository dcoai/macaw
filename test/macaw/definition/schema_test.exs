defmodule Macaw.Definition.SchemaTest do
  @moduledoc """
  A schema's map and JSON forms (spec/15 §1), moved from macaw_data (#480, #484): the
  tests it held, unchanged in what they assert.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.Data.Schema
  alias Macaw.Definition.Schema, as: Form

  doctest Form

  @tag verifies: "definition-schema-form"
  test "the map form is sorted pairs, every name, state, role and word by its spelling" do
    schema =
      Schema.new!(%{
        "where" => %{type: :point, window: true},
        state: %{
          type: :category,
          order: [:ok, "warn"],
          status: %{:ok => :good, "warn" => :warning},
          values: [%{value: :ok, name: "OK"}, %{value: "warn"}]
        },
        latency: %{
          type: :number,
          unit: "s",
          quantity: :duration,
          bounds: [0, nil],
          identity: false
        }
      })

    assert Form.to_map(schema) == [
             [
               "latency",
               %{
                 "type" => "number",
                 "unit" => "s",
                 "quantity" => "duration",
                 "bounds" => [0, nil]
               }
             ],
             [
               "state",
               %{
                 "type" => "category",
                 "order" => ["ok", "warn"],
                 "status" => [["ok", "good"], ["warn", "warning"]],
                 "values" => [%{"value" => "ok", "name" => "OK"}, "warn"]
               }
             ],
             ["where", %{"type" => "point", "window" => true}]
           ]

    assert JSON.decode!(Form.to_json(schema)) ==
             %{"$version" => 1, "fields" => Form.to_map(schema)}
  end

  @tag verifies: "definition-schema-round-trip"
  test "entries with names and a :term field round-trip, with an equal version" do
    values = for i <- 0..4, do: %{value: "v#{i}", name: "Value #{i}"}
    schema = Schema.new!(%{s: %{type: :category, values: values}, c: %{type: :term}})

    assert {:ok, back} = Form.from_json(Form.to_json(schema))
    assert back == schema
    assert Schema.version(back) == Schema.version(schema)
  end

  @tag verifies: "definition-schema-round-trip"
  test "a schema spelled with atoms and with strings is one schema, through JSON too" do
    atoms = Schema.new!(%{state: %{type: :category, order: [:ok, :down]}, host: %{type: :text}})
    assert {:ok, ^atoms} = Form.from_json(Form.to_json(atoms))

    # Never of a representation: the JSON form is an adapter the version does not go through.
    refute {:ok, Schema.version(atoms)} ==
             Macaw.Layers.Document.digest(%{"fields" => Form.to_map(atoms)})
  end

  @tag verifies: "definition-schema-read"
  test "an entry's color read from JSON is refused by name, in any form" do
    for text <- [
          ~s("#2e7d32"),
          ~s({"$rgb":"#2e7d32"}),
          ~s({"$color":"good"}),
          ~s({"$hex":"#fff"})
        ] do
      json = ~s([["s",{"type":"category","values":[{"value":"a","color":#{text}}]}]])

      assert Form.from_json(json) ==
               {:error, [{["s", :values, 0, "color"], :unknown_entry_key}]},
             text
    end
  end

  @tag verifies: "definition-schema-read"
  test "a schema holds no URL: its reader never reads $url, so one is refused by type" do
    url = ~s({"$url":"https://example.com/x"})

    json =
      ~s([["c",{"type":"category","values":[{"value":#{url}}]}],) <>
        ~s(["n",{"type":"number","unit":#{url},"label":#{url}}]])

    assert {:error, faults} = Form.from_json(json)

    assert Enum.map(faults, &elem(&1, 0)) ==
             [["c", :values, 0, :value], ["n", :label], ["n", :unit]]

    refute inspect(faults) =~ "Macaw.Layers.Url"
  end

  @tag verifies: "definition-schema-read"
  test "from_json/2 reads words through their vocabularies, names and states as strings, and refuses by new/1" do
    json =
      ~s([["v",{"type":"number","quantity":"duration","polarity":"lower_is_better","metric_kind":"gauge"}],["s",{"type":"category","order":["ok"],"status":[["ok","good"]]}]])

    {:ok, schema} = Form.from_json(json)

    assert Schema.fetch(schema, "v") ==
             {:ok,
              %{
                type: :number,
                quantity: :duration,
                polarity: :lower_is_better,
                metric_kind: :gauge
              }}

    assert Schema.fetch(schema, "s") ==
             {:ok, %{type: :category, order: ["ok"], status: %{"ok" => "good"}}}

    # A word outside its vocabulary stays a string, and new/1 refuses it by name.
    assert Form.from_json(~s([["v",{"type":"float","scale":2}]])) ==
             {:error,
              [
                {["v", :type], {:enum, [:time, :number, :category, :text, :point, :term]}},
                {["v", "scale"], :unknown_key}
              ]}

    assert Form.from_json(~s({"v":1})) == {:error, [{["fields"], :required}]}
    assert Form.from_json("[") |> elem(0) == :error

    assert Form.from_json(~s([["v",{"type":"number"}]]), limits: [bytes: 5]) ==
             {:error, [{[], {:limit, :bytes, 5, 25}}]}

    assert {:error, [{_, {:limit, :depth, 2, 3}}]} =
             Form.from_json(~s([["v",{"type":"number"}]]), limits: [depth: 2])

    # Limits that are none are faults under [:limits], nothing read.
    assert Form.from_json(~s([["v",{"type":"number"}]]), limits: [items: "many"]) ==
             {:error, [{[:limits, :items], {:limit_value, 100_000}}]}
  end

  @tag verifies: "definition-schema-document"
  test "the JSON document is an object stamped with the form's version; the map form stays the list" do
    schema = Schema.new!(%{v: %{type: :number}, s: %{type: :category, order: [:ok]}})

    assert JSON.decode!(Form.to_json(schema)) ==
             %{"$version" => 1, "fields" => Form.to_map(schema)}

    assert is_list(Form.to_map(schema))
    assert {:ok, ^schema} = Form.from_json(Form.to_json(schema))

    # A newer stamp is refused by name before anything else is read, the fields unread.
    assert Form.from_json(~s({"$version":2,"fields":"anything"})) ==
             {:error, [{[], {:newer_schema, 2, 1}}]}

    assert Form.from_json(~s({"$version":0,"fields":[]})) ==
             {:error, [{["$version"], {:type, :pos_integer}}]}

    # The kernel's reasons read in the kernel's words.
    assert Schema.format_error({[], {:newer_schema, 2, 1}}) ==
             "schema: needs schema v2, this is v1"

    assert {:error, [malformed]} = Form.from_json(~s({"$version":1,"fields":[}))
    assert Schema.format_error(malformed) =~ "schema: JSON does not parse"

    # The object holds the stamp and the fields, and nothing else.
    assert Form.from_json(~s({"$version":1,"fields":[],"extra":1})) ==
             {:error, [{["extra"], :unknown_key}]}

    assert Form.from_json(~s({"$version":1})) == {:error, [{["fields"], :required}]}

    assert Form.from_json(~s({"$version":1,"fields":{"v":1}})) ==
             {:error, [{[], {:type, :schema}}]}
  end

  @tag verifies: "definition-schema-legacy"
  test "a legacy list document is lifted to version 1, held to the kernel's limits" do
    schema = Schema.new!(%{v: %{type: :number}, s: %{type: :category, order: [:ok]}})
    legacy = JSON.encode!(Form.to_map(schema))

    assert String.starts_with?(legacy, "[")
    assert Form.from_json(legacy) == {:ok, schema}

    # Its bytes and nesting are held to the limits before it is lifted.
    assert {:error, [{[], {:limit, :bytes, 5, _}}]} = Form.from_json(legacy, limits: [bytes: 5])
    assert {:error, [{_, {:limit, :depth, 2, _}}]} = Form.from_json(legacy, limits: [depth: 2])

    # A root that is neither an object nor a list is the kernel's refusal by type.
    assert Form.from_json(~s("v")) == {:error, [{[], {:type, :map}}]}
    assert Form.from_json("12") == {:error, [{[], {:type, :map}}]}
  end

  # The map form read without JSON, as a derived source's reader reads an output schema.
  @tag verifies: "definition-schema-read"
  test "from_map/1 reads the map form to_map/1 writes, and refuses anything but [string, map] pairs" do
    schema =
      Schema.new!(%{
        v: %{type: :number, quantity: :duration, polarity: :lower_is_better},
        s: %{type: :category, order: [:ok], status: %{ok: :good}}
      })

    assert Form.from_map(Form.to_map(schema)) == {:ok, schema}
    assert Form.from_map([["v", %{"type" => "float"}]]) |> elem(0) == :error

    for other <- [%{"v" => %{"type" => "number"}}, [[:v, %{"type" => "number"}]], [["v"]], nil] do
      assert Form.from_map(other) == {:error, [{[], {:type, :schema}}]}, inspect(other)
    end

    # A status read from the map form is judged by new/1, at its path.
    now = ~U[2026-01-01 00:00:00Z]

    assert Form.from_map([["a", %{"type" => "category", "status" => now, "order" => ["x"]}]]) ==
             {:error, [{["a", :status], {:type, :status}}]}
  end

  @tag verifies: "definition-schema-read"
  test "from_map/1 answers a struct as a description or a value entry at its path" do
    now = ~U[2026-01-01 00:00:00Z]

    assert Form.from_map([["a", now]]) == {:error, [{["a"], {:type, :description}}]}
    assert Form.from_map([["a", 1..2]]) == {:error, [{["a"], {:type, :description}}]}

    # A struct that enumerates as a description's pairs is no description.
    pairs = MapSet.new([{"type", "number"}])
    assert Form.from_map([["a", pairs]]) == {:error, [{["a"], {:type, :description}}]}

    assert Form.from_map([["a", %{"type" => "category", "values" => ["up", now]}]]) ==
             {:error, [{["a", :values], {:type, :values}}]}

    # The root keeps its own fault, and the other descriptions are still judged.
    assert Form.from_map(now) == {:error, [{[], {:type, :schema}}]}

    assert Form.from_map([["a", now], ["b", %{"type" => "number"}]]) ==
             {:error, [{["a"], {:type, :description}}]}

    # A document embedding the schema answers it under `schema`.
    assert Macaw.Definition.Derived.from_map(%{"schema" => [["a", now]]})
           |> then(fn {:error, faults} -> {[:schema, "a"], {:type, :description}} in faults end)
  end

  @tag verifies: "definition-schema-twins"
  test "the ! twins answer the value, or raise ArgumentError naming every fault" do
    schema = Schema.new!(%{v: %{type: :number}})
    assert Form.from_map!(Form.to_map(schema)) == schema
    assert Form.from_json!(Form.to_json(schema)) == schema

    assert_raise ArgumentError, ~r/not a schema:\n  v.type/, fn ->
      Form.from_map!([["v", %{"type" => "float"}]])
    end

    assert_raise ArgumentError, ~r/not a schema/, fn -> Form.from_json!("[") end
  end

  @tag verifies: "definition-schema-round-trip"
  property "a schema read back from its JSON form has its version and its JSON" do
    check all(fields <- schema_fields()) do
      schema = Schema.new!(fields)
      assert {:ok, back} = Form.from_json(Form.to_json(schema))
      assert Schema.version(back) == Schema.version(schema)
      assert Form.to_json(back) == Form.to_json(schema)
      # Spelled with strings, as JSON spells it, the schema is read back exactly.
      assert Form.from_json(Form.to_json(back)) == {:ok, back}
    end
  end

  # Generated valid schemas: names, types and the keys each type takes.
  defp schema_fields do
    name = map(string(:alphanumeric, min_length: 1, max_length: 6), &("f" <> &1))

    state =
      one_of([
        string(:alphanumeric, min_length: 1, max_length: 4),
        member_of([:a, :b, :c]),
        integer(0..9)
      ])

    description =
      one_of([
        fixed_map(%{type: constant(:time)}),
        map(
          {member_of(["s", "ms", "By", "%", nil]),
           member_of([:higher_is_better, :lower_is_better, :neutral]), float()},
          fn {unit, polarity, target} ->
            %{type: :number, polarity: polarity, target: target}
            |> then(&if(unit, do: Map.put(&1, :unit, unit), else: &1))
          end
        ),
        map(
          uniq_list_of(state, min_length: 1, max_length: 4, uniq_fun: &to_string/1),
          fn states ->
            %{type: :category, order: states, values: states, label: "States"}
          end
        ),
        bind(
          uniq_list_of(state, min_length: 1, max_length: 4, uniq_fun: &to_string/1),
          fn states ->
            map(list_of(string(:printable, max_length: 8), length: length(states)), fn names ->
              %{type: :category, values: Enum.zip_with(states, names, &%{value: &1, name: &2})}
            end)
          end
        ),
        fixed_map(%{type: constant(:text), identity: boolean()}),
        fixed_map(%{type: constant(:point), continuity: float(min: 0.1, max: 100.0)}),
        fixed_map(%{type: constant(:term), label: constant("Any")})
      ])

    map_of(name, description, max_length: 5)
  end
end
