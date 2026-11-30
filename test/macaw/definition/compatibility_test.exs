defmodule Macaw.Definition.CompatibilityTest do
  @moduledoc """
  Documents written before the move read back the same (spec/15, #480, #484). Each
  document below is what macaw_data's own reader wrote (macaw_data at eb72a85, before
  macaw_data#454 removed it), kept byte for byte: macaw's reader reads it to the value it
  was written from, and writes it back byte for byte.
  """
  use ExUnit.Case, async: true

  alias Macaw.Data.{Derived, Schema}
  alias Macaw.Data.Source.Static
  alias Macaw.Definition

  @schema_json ~S({"$version":1,"fields":[["at",{"type":"time","window":true}],["latency",{"polarity":"lower_is_better","quantity":"duration","type":"number","unit":"ms"}],["state",{"order":["ok","down"],"status":[["down","bad"],["ok","good"]],"type":"category","values":[{"name":"OK","value":"ok"},"down"]}]]})

  @derived_json ~S({"$version":2,"elixir":"fn rows -> %{state: :ok} end","from":[{"$input":["hosts",{"last":20}]}],"id":"health","per":{"$atom":"identity"},"schema":[["host",{"identity":true,"type":"category"}],["state",{"type":"category","values":["ok","bad"]}]]})

  @static_json ~S({"$version":1,"captured":false,"delivery":{"columns":[["host","text",["a","b"]],["t","time",[{"$time":"2026-11-30T00:00:00Z"},{"$time":"2026-11-30T00:01:00Z"}]],["v","number",[1.5,null]]],"origin":null,"schema":"c22c342f498a472aced6901c42dab6209fbaffb39651f3be4c6803911e935374","served":{"capped":false,"complete_until":null,"note":null,"ordered":null,"params":{},"position":null,"reduced_by":null,"reduced_with":null,"resolution":null,"stale":false,"window":null}},"description":{"chunk_span":null,"idle_after":null,"lateness":null,"params":{"unit":{"default":"ms","type":"text"}},"schema":[["host",{"type":"text"}],["t",{"type":"time","window":true}],["v",{"type":"number"}]],"supports":[],"viewer_independent":true}})

  @tag verifies: "definition-compatibility"
  test "a schema document macaw_data wrote reads back to its schema, and is written the same" do
    schema =
      Schema.new!(%{
        "state" => %{
          type: :category,
          order: ["ok", "down"],
          status: %{"ok" => :good, "down" => :bad},
          values: [%{value: "ok", name: "OK"}, "down"]
        },
        "latency" => %{
          type: :number,
          unit: "ms",
          quantity: :duration,
          polarity: :lower_is_better
        },
        "at" => %{type: :time, window: true}
      })

    assert Definition.Schema.from_json(@schema_json) == {:ok, schema}
    assert Definition.Schema.to_json(schema) == @schema_json
  end

  @tag verifies: "definition-compatibility"
  test "a derived source document macaw_data wrote reads back to its source, and is written the same" do
    derived =
      Derived.new!(
        id: :health,
        from: [hosts: %{last: 20}],
        per: :identity,
        schema: %{
          host: %{type: :category, identity: true},
          state: %{type: :category, values: [:ok, :bad]}
        },
        elixir: "fn rows -> %{state: :ok} end"
      )

    assert Definition.Derived.from_json(@derived_json) == {:ok, derived}
    assert Definition.Derived.to_json(derived) == {:ok, @derived_json}
  end

  @tag verifies: "definition-compatibility"
  test "a static source document macaw_data wrote reads back to its source, and is written the same" do
    static =
      Static.new!(
        [
          %{"t" => ~U[2026-11-30 00:00:00Z], "v" => 1.5, "host" => "a"},
          %{"t" => ~U[2026-11-30 00:01:00Z], "v" => nil, "host" => "b"}
        ],
        params: %{"unit" => %{type: :text, default: "ms"}}
      )

    assert {:ok, read} = Definition.Static.from_json(@static_json)
    assert read.description == static.description
    assert Definition.Static.to_json(read) == {:ok, @static_json}
    assert Definition.Static.to_json(static) == {:ok, @static_json}
  end
end
