defmodule Macaw.Test.Birds do
  @moduledoc false
  # A source of birds for the view controls' tests (spec/05 §6.7, #452): its rows filtered
  # by its `range` param when one is given, as a host's source reads a request param, and
  # served in the request's order, which it supports.
  @behaviour Macaw.Data.Source

  alias Macaw.Data.{Delivery, Schema}
  alias Macaw.Data.Source.{Description, Order}

  defstruct rows: nil

  @schema Schema.new!(%{
            "name" => %{type: :text, identity: true},
            "range" => %{type: :category},
            "wingspan" => %{type: :number}
          })

  @rows [
    %{"name" => "Hyacinth", "range" => "south", "wingspan" => 140},
    %{"name" => "Scarlet", "range" => "central", "wingspan" => 110},
    %{"name" => "Military", "range" => "central", "wingspan" => 100},
    %{"name" => "Lear's", "range" => "east", "wingspan" => 120},
    %{"name" => "Spix's", "range" => "east", "wingspan" => 90}
  ]

  @doc false
  def rows, do: @rows

  @impl true
  def describe(%__MODULE__{}, _context),
    do:
      Description.new(
        schema: @schema,
        params: %{"range" => %{type: :category, default: nil}},
        supports: [:order]
      )

  @impl true
  def fetch(%__MODULE__{} = source, request) do
    rows = source.rows || @rows

    rows =
      case request.params["range"] do
        nil -> rows
        range -> Enum.filter(rows, &(&1["range"] == range))
      end

    Delivery.new(Order.sort!(rows, request.order, @schema),
      types: %{"name" => :text, "range" => :category, "wingspan" => :number},
      schema: Schema.version(@schema),
      served: [ordered: if(request.order != [], do: :source), params: request.params]
    )
  end
end
