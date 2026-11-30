defmodule Macaw.Definition.DerivedTest do
  @moduledoc """
  A derived source's map and JSON forms (spec/15 §2), moved from macaw_data (#480, #484):
  the tests it held, unchanged in what they assert.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Macaw.Data.{Derived, Schema}
  alias Macaw.Definition.Derived, as: Form
  alias Macaw.Definition.Schema, as: SchemaForm
  alias Macaw.Test.Atoms

  doctest Form

  defp health(overrides \\ []) do
    Keyword.merge(
      [
        id: :health,
        from: [hosts: %{last: 20}],
        per: :identity,
        schema: %{
          host: %{type: :category, identity: true},
          state: %{type: :category, values: [:ok, :warning, :error]}
        },
        elixir: "fn rows -> %{state: if(Enum.at(rows, -1).cpu > 90, do: :error, else: :ok)} end"
      ],
      overrides
    )
  end

  @tag verifies: "definition-derived-inverse"
  test "from_map(to_map) and from_json(to_json) give the source back, schema as given" do
    for source <- form_sources() do
      assert {:ok, map} = Form.to_map(source)
      assert map |> JSON.encode!() |> JSON.decode!() == map
      assert Form.from_map(map) == {:ok, source}

      assert {:ok, json} = Form.to_json(source)
      assert {:ok, read} = Form.from_json(json)
      assert read == source
      assert read.schema.version == source.schema.version
    end
  end

  @tag verifies: "definition-derived-inverse"
  test "the tags are the kernel's and the source's own, the schema in its own form" do
    [health, path, timed, regioned | _] = form_sources()

    assert {:ok, %{"id" => "health", "from" => [input], "per" => per, "schema" => schema}} =
             Form.to_map(health)

    assert input == %{"$input" => ["hosts", %{"last" => 20}]}
    assert per == %{"$atom" => "identity"}
    assert schema == SchemaForm.to_map(health.schema)

    assert {:ok, %{"per" => %{"$identity" => ["ops", "hosts"]}}} = Form.to_map(path)

    assert {:ok, %{"from" => [%{"$input" => [%{"$source" => "vm.memory"}, window]}]}} =
             Form.to_map(timed)

    assert window == %{"window" => [%{"$time" => "2026-10-27T00:00:00Z"}, nil]}

    # A region is keyed by field names: a name spelled like a key stays a name, and one
    # that starts with `$` is escaped.
    assert {:ok, %{"from" => [%{"$input" => ["places", request]}]}} = Form.to_map(regioned)
    assert request["region"] == %{"pop" => [1, 9], "window" => [0, 1], "$$p" => [2, 3]}
    assert request["box"] == %{"west" => 175, "south" => -20, "east" => -175, "north" => -15}

    {:ok, json} = Form.to_json(health)
    assert %{"$version" => 2} = JSON.decode!(json)
  end

  @tag verifies: "definition-derived-inverse"
  test "input: :columns is written as \"input\", :rows not at all; a version 1 document reads as rows" do
    columns = Derived.new!(health(input: :columns))
    rows = Derived.new!(health())

    assert {:ok, %{"input" => %{"$atom" => "columns"}} = map} = Form.to_map(columns)
    assert Form.from_map(map) == {:ok, columns}
    assert {:ok, json} = Form.to_json(columns)
    assert Form.from_json(json) == {:ok, columns}

    assert {:ok, map} = Form.to_map(rows)
    refute Map.has_key?(map, "input")
    assert Form.from_map(Map.put(map, "input", %{"$atom" => "rows"})) == {:ok, rows}

    # Version 1 had no input: its sources read rows, and step to version 2 as they are.
    {:ok, json} = Form.to_json(rows)
    old = json |> JSON.decode!() |> Map.put("$version", 1) |> JSON.encode!()
    assert Form.from_json(old) == {:ok, rows}

    newer = json |> JSON.decode!() |> Map.put("$version", 3) |> JSON.encode!()
    assert {:error, [{[], {:newer_schema, 3, 2}}]} = Form.from_json(newer)
  end

  @tag verifies: "definition-derived-gates"
  test "from_json holds a document to the gates before reading it" do
    {:ok, json} = Form.to_json(hd(form_sources()))

    assert {:error, [{[], {:limit, :bytes, 10, _}}]} = Form.from_json(json, limits: [bytes: 10])

    assert {:error, [{["from", 0, "$input"], {:limit, :depth, 3, _}}]} =
             Form.from_json(json, limits: [depth: 3])

    # Limits that are none are faults under [:limits], nothing read.
    assert Form.from_json(json, limits: [depth: -1]) ==
             {:error, [{[:limits, :depth], {:limit_value, 64}}]}

    assert Form.from_map(JSON.decode!(json), limits: :none) ==
             {:error, [{[:limits], {:type, :keyword}}]}

    newer = json |> JSON.decode!() |> Map.put("$version", 3)
    assert {:error, [{[], {:newer_schema, 3, 2}}]} = Form.from_map(newer)
    assert {:error, [{[], {:newer_schema, 3, 2}}]} = Form.from_json(JSON.encode!(newer))
  end

  @tag verifies: "definition-derived-gates"
  test "an unknown key, tag or atom is refused by name" do
    {:ok, map} = Form.to_map(hd(form_sources()))

    assert {:error, [{["nope"], :unknown_key}]} = Form.from_map(Map.put(map, "nope", 1))

    assert {:error, [{["elixir"], {:unknown_tag, "$evil"}}]} =
             Form.from_map(Map.put(map, "elixir", %{"$evil" => "x"}))

    # A `$atom` outside the form's atoms is named by its spelling.
    assert {:error, [{[:per], {:unknown_atom, "sideways"}} = fault]} =
             Form.from_map(Map.put(map, "per", %{"$atom" => "sideways"}))

    assert Derived.format_error(fault) =~ ~s(per: "sideways" is not an atom this reader knows)

    assert {:error, [{[:from, 0], {:unknown_tag, "$input"}}]} =
             Form.from_map(Map.put(map, "from", [%{"$input" => ["hosts"]}]))

    # The schema is read by its own adapter, its faults under `schema`.
    assert {:error, [{[:schema], {:type, :schema}}]} =
             Form.from_map(Map.put(map, "schema", %{"n" => 1}))

    assert {:error, [{[:schema, "n", :type], {:enum, _}}]} =
             Form.from_map(Map.put(map, "schema", [["n", %{"type" => "nope"}]]))

    # The old private form is no form: its pair lists are refused at their paths.
    old = %{map | "from" => [["hosts", %{"last" => 20}]], "per" => "identity"}

    assert {:error, [{[:from, 0], {:type, :input}}, {[:per], {:enum, [:identity]}}]} =
             Form.from_map(old)
  end

  @tag verifies: "definition-derived-no-url"
  test "a derived source holds no URL: a $url at a window's bound is refused at its path" do
    {:ok, map} = Form.to_map(hd(form_sources()))
    [input] = map["from"]
    %{"$input" => [name, _window]} = input

    put_window = fn window -> %{map | "from" => [%{"$input" => [name, window]}]} end

    # Every scheme is refused, https too: no host has a URL to allow in a derived source.
    for {text, reason} <- [
          {"https://example.com/x", :scheme},
          {"javascript:alert(1)", :scheme},
          {"data:image/png;base64,AAAA", :scheme}
        ] do
      url = %{"$url" => text}

      assert {:error, [{[:from, 0, :window, :window, 0], {:url, ^reason}} = fault]} =
               Form.from_map(put_window.(%{"window" => [url, nil]}))

      assert {:error, [{[:from, 0, :window, :region, "pop", 1], {:url, ^reason}}]} =
               Form.from_json(JSON.encode!(put_window.(%{"region" => %{"pop" => [0, url]}})))

      # The kernel's reason in the kernel's words (`Macaw.Layers.Words`), which macaw_data,
      # on macaw_base alone, no longer holds (#486).
      words = Form.format_error(fault)
      assert words =~ "from.0.window.window.0: the URL's scheme is refused"
      refute words =~ text
    end

    # A URL that is no URL is refused by the kernel's reader at the document's path, as it
    # refuses any payload of a tag it reads, again never quoted.
    assert {:error, [{[:from, 0, "$input", 1, :window, 0], {:url, :userinfo}} = fault]} =
             Form.from_map(put_window.(%{"window" => [%{"$url" => "https://u:secret@h/"}, nil]}))

    assert Form.format_error(fault) =~ "from.0.$input.1.window.0: the URL"
    refute Form.format_error(fault) =~ "secret"

    # A source with no URL reads as it did.
    assert {:ok, _} = Form.from_map(map)
  end

  @tag verifies: "definition-derived-gates"
  test "Derived.new/1 takes the value only: a map form is refused key by key" do
    {:ok, map} = Form.to_map(hd(form_sources()))
    assert {:error, faults} = Derived.new(map)

    for key <- Map.keys(map), do: assert({[key], :unknown_key} in faults)
    for key <- [:id, :from, :schema, :elixir], do: assert({[key], :required} in faults)
  end

  # Checked on the document's own names, never the node's atom count (macaw_data#1).
  @tag verifies: "definition-derived-gates"
  test "reading a document makes no atom of its names" do
    [id, input, field, path, key] = names = for _ <- 1..5, do: Atoms.fresh()

    json =
      JSON.encode!(%{
        "id" => id,
        "from" => [%{"$input" => [[path, input], %{"region" => %{field => [0, 1]}}]}],
        "schema" => [[field, %{"type" => "number"}]],
        "function" => id,
        key => 1
      })

    assert {:error, [{[^key], :unknown_key}]} = Form.from_json(json)

    {:ok, source} = Form.from_json(json |> JSON.decode!() |> Map.delete(key) |> JSON.encode!())

    assert source.from == [{[path, input], %{region: %{field => [0, 1]}}}]
    assert Atoms.made(names) == []
  end

  @tag verifies: "definition-derived-twins"
  test "the ! twins answer the source, or raise ArgumentError naming every fault" do
    source = hd(form_sources())
    {:ok, map} = Form.to_map(source)
    {:ok, json} = Form.to_json(source)

    assert Form.from_map!(map) == source
    assert Form.from_json!(json) == source

    assert_raise ArgumentError, ~r/not a derived source:\n  nope/, fn ->
      Form.from_map!(Map.put(map, "nope", 1))
    end

    assert_raise ArgumentError, ~r/not a derived source/, fn -> Form.from_json!("[") end
  end

  @tag verifies: "definition-derived-inverse"
  property "every source with a form reads back from its map and JSON forms" do
    check all(source <- form_source()) do
      assert {:ok, map} = Form.to_map(source)
      assert map |> JSON.encode!() |> JSON.decode!() == map
      assert Form.from_map(map) == {:ok, source}
      assert {:ok, json} = Form.to_json(source)
      assert Form.from_json(json) == {:ok, source}
    end
  end

  # Names a form must keep as names: spellings of its keys and tags, and of `$` data.
  @spellings ~w(window last region id from per identity schema $p $$q $atom $input a.b x)

  defp form_name, do: one_of([member_of(@spellings), string(:alphanumeric, min_length: 1)])

  # A map of distinct keys, as a list of pairs unique by key: it never gives up.
  defp distinct_map(key, value, opts) do
    {key, value}
    |> uniq_list_of(Keyword.put(opts, :uniq_fun, &elem(&1, 0)))
    |> map(&Map.new/1)
  end

  defp form_input do
    gen all(
          name <-
            one_of([
              form_name(),
              map(form_name(), &{:source, &1}),
              list_of(form_name(), min_length: 1, max_length: 3)
            ]),
          window <- form_window()
        ) do
      {name, window}
    end
  end

  defp form_window do
    instant = map(integer(0..1_000_000), &DateTime.from_unix!/1)

    one_of([
      constant(nil),
      map(positive_integer(), &%{last: &1}),
      map({instant, integer(1..1000)}, fn {from, d} ->
        %{window: [from, DateTime.add(from, d)], latest: true}
      end),
      map(distinct_map(form_name(), integer(0..9), min_length: 1, max_length: 3), fn region ->
        %{region: Map.new(region, fn {field, from} -> {field, [from, from + 1]} end)}
      end)
    ])
  end

  defp form_source do
    gen all(
          id <- form_name(),
          inputs <- map(list_of(form_input(), min_length: 1, max_length: 3), &distinct/1),
          fields <-
            distinct_map(form_name(), member_of([:number, :category, :term]),
              min_length: 1,
              max_length: 4
            ),
          function <- one_of([constant(nil), form_name()]),
          per <- member_of([nil, :identity, :named])
        ) do
      per =
        case {per, inputs} do
          {:identity, [_one]} -> :identity
          {:named, [{name, _window} | _]} -> {:identity, name}
          _other -> nil
        end

      schema =
        Map.new(fields, fn
          {name, :category} ->
            {name, %{type: :category, values: [%{value: name, name: "A #{name}"}]}}

          {name, type} ->
            {name, %{type: type}}
        end)

      Derived.new!(
        id: id,
        from: inputs,
        schema: schema,
        function: function,
        elixir: if(function == nil, do: "fn x -> x end"),
        per: per
      )
    end
  end

  # Inputs read under distinct keys.
  defp distinct(inputs), do: Enum.uniq_by(inputs, fn {name, _window} -> Derived.key(name) end)

  defp form_sources do
    [
      Derived.new!(health()),
      Derived.new!(health(per: {:identity, ["ops", "hosts"]}, from: [{["ops", "hosts"], nil}])),
      Derived.new!(
        id: :s,
        from: [{{:source, "vm.memory"}, %{window: [~U[2026-10-27 00:00:00Z], nil]}}],
        schema: %{n: %{type: :number}},
        function: :s
      ),
      Derived.new!(
        id: :r,
        from: [
          {"places",
           %{
             box: %{west: 175, south: -20, east: -175, north: -15},
             region: %{"pop" => [1, 9], "$p" => [2, 3], window: [0, 1]},
             latest: true
           }}
        ],
        schema: %{
          n: %{type: :number},
          s: %{
            type: :category,
            values: [%{value: :ok, name: "OK"}, %{value: :bad, name: "Bad"}]
          }
        },
        elixir: "fn x -> x end"
      ),
      Derived.new!(
        id: :t,
        from: [
          {:hosts, %{window: [~U[2026-10-27 00:00:00Z], ~U[2026-10-28 00:00:00Z]]}},
          {:load, %{region: %{"at" => [~U[2026-10-27 00:00:00Z], nil]}}}
        ],
        per: {:identity, :hosts},
        schema: %{host: %{type: :category, identity: true}},
        function: :t
      )
    ]
  end

  # The output schema read back is the schema written: Schema.new!/1 of the same fields.
  test "an output schema's map form reads back to the schema" do
    schema = Schema.new!(%{n: %{type: :number}})
    assert SchemaForm.from_map(SchemaForm.to_map(schema)) == {:ok, schema}
  end
end
