defmodule Macaw.ColorTypeTest do
  # `:color` is macaw's own type (spec/03 §1.1, #479, #481): macaw_data holds no color, so
  # a color parameter is a `:term` one to it, and macaw judges each value as a color.
  use ExUnit.Case, async: true

  import Macaw.Layers.Color, only: [sigil_RGB: 2]

  alias Macaw.Builtin.Text
  alias Macaw.ColorType
  alias Macaw.Data.Parameter
  alias Macaw.Page.Param
  alias Macaw.State.Source

  @colors [
    ~RGB"#3b6fa8",
    {:color, "good"},
    {:alpha, {:color, "bad"}, 0.74},
    {:ramp, "status", 0.5}
  ]
  @not_colors ["#3b6fa8", "red", 3, nil, {:color, ""}, %{}]

  @tag verifies: "state-color-type"
  test "a color is a literal or a theme's color value, never a string" do
    for color <- @colors, do: assert(ColorType.color?(color), inspect(color))
    for other <- @not_colors, do: refute(ColorType.color?(other), inspect(other))
  end

  @tag verifies: "state-color-type"
  test "to macaw_data a :color parameter is a :term one, and no color code of its is used" do
    assert ColorType.to_data(%{type: :color, default: nil}) == %{type: :term, default: nil}
    assert ColorType.to_data(%{type: :number}) == %{type: :number}

    # macaw_data takes no :color: the type is macaw's alone.
    assert {:error, [{[:type], {:enum, _types}}]} = Parameter.check(%{type: :color})
    refute function_exported?(Macaw.Data.Schema, :value_colors, 2)
  end

  @tag verifies: "state-color-type"
  test "check/1 and validate/2 judge a :color parameter's default, values and given value" do
    assert ColorType.check(%{type: :color, default: {:color, "info"}}) == :ok

    assert ColorType.check(%{type: :color, default: "red", values: [~RGB"#000000", 3]}) ==
             {:error,
              [
                {[:default], :not_in_values},
                {[:default], {:type, :color}},
                {[:values, 1], {:type, :color}}
              ]}

    params = %{"fill" => %{type: :color, default: nil}, "n" => %{type: :number}}

    assert ColorType.validate(params, %{"fill" => {:color, "good"}, "n" => 1}) ==
             {:ok, %{"fill" => {:color, "good"}, "n" => 1}}

    assert ColorType.validate(params, %{"n" => 1}) == {:ok, %{"fill" => nil, "n" => 1}}

    assert ColorType.validate(params, %{"fill" => "red", "n" => "x"}) ==
             {:error, [{["fill"], {:type, :color}}, {["n"], {:type, :number}}]}
  end

  @tag verifies: "state-color-type"
  test "a :color state source and page param take colors and refuse anything else at its path" do
    assert {:ok, tint} = Source.new(%{type: :color, values: [~RGB"#000000", {:color, "good"}]})
    assert Source.judge(tint, {:color, "good"}) == {:ok, {:color, "good"}}
    assert Source.judge(tint, {:color, "bad"}) == {:error, {:not_allowed, {:color, "bad"}}}

    {:ok, any} = Source.new(%{type: :color})
    assert Source.judge(any, "red") == {:error, {:type, :color}}

    assert {:error, [{[:values], {:type, {:list, :color}}}]} =
             Source.new(%{type: :color, values: [1]})

    assert {%{"fill" => %{type: :color}}, []} = Param.build(%{"fill" => %{type: :color}}, [])

    assert {_params, [{[:params, "fill", :default], {:type, :color}}]} =
             Param.build(%{"fill" => %{type: :color, default: 3}}, [])
  end

  @tag verifies: "state-color-type"
  test "a built-in draws a :term cell of a color as the color, and any other term, never raising" do
    assert Text.value(~RGB"#3b6fa8") == Macaw.Layers.Color.to_css(~RGB"#3b6fa8")
    assert Text.value({:color, "good"}) == "good"
    assert Text.value({-73.5, 45.5}) == "-73.5, 45.5"
    assert Text.value(%{"a" => 1}) == ~s(%{"a" => 1})
    assert Text.value({:alpha, {:color, "bad"}, 0.74}) == inspect({:alpha, {:color, "bad"}, 0.74})
    assert Text.value([1, 2]) == "[1, 2]"
  end
end
