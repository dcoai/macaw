defmodule Macaw.StateLiveTest do
  # A click on a table's sort button, end to end through a LiveView (spec/03 §1.6). The
  # LiveView is driven as LiveView's client drives it, without an endpoint: a click sends
  # the button's phx-click as the event and its phx-value-* attributes and value as params.
  use ExUnit.Case, async: true

  alias Macaw.Test.StatusLive
  alias Phoenix.LiveView.Socket

  defp html(socket),
    do: socket.assigns |> StatusLive.render() |> Phoenix.LiveViewTest.rendered_to_string()

  defp hosts(html),
    do: Regex.scan(~r/<td>([abc])<\/td>/, html, capture: :all_but_first) |> List.flatten()

  # The event and params LiveView's client sends for a click on the element.
  defp click(html, selector) do
    button = html |> LazyHTML.from_fragment() |> LazyHTML.query(selector)
    [attributes] = LazyHTML.attributes(button)
    attributes = Map.new(attributes)

    params =
      for {"phx-value-" <> key, value} <- attributes,
          into: Map.take(attributes, ["value"]),
          do: {key, value}

    {Map.fetch!(attributes, "phx-click"), params}
  end

  @tag verifies: "state-live"
  test "a click on a sort button reaches handle_event as mw-event, and the rows re-order" do
    # Socketless, the first render: the initial sort, v ascending.
    {:ok, first} = StatusLive.mount(%{}, %{}, %Socket{})
    assert hosts(html(first)) == ["b", "a", "c"]

    # Connected, a click on the host header's sort button.
    {:ok, socket} = StatusLive.mount(%{}, %{}, %Socket{transport_pid: self()})
    assert hosts(html(socket)) == ["b", "a", "c"]

    {event, params} = click(html(socket), ~s(th button[value="host"]))
    assert event == "mw-event"
    assert {:noreply, clicked} = StatusLive.handle_event(event, params, socket)

    assert clicked.assigns.faults == []
    assert Macaw.State.get(clicked.assigns.state, "sort") == {:ok, "host"}
    assert hosts(html(clicked)) == ["a", "b", "c"]

    assert html(clicked) =~
             ~s(<th scope="col" aria-sort="ascending"><button type="button" phx-click="mw-event")

    {event, params} = click(html(clicked), ~s(th button[value="t"]))
    {:noreply, by_t} = StatusLive.handle_event(event, params, clicked)
    assert Macaw.State.get(by_t.assigns.state, "sort") == {:ok, "t"}
    assert hosts(html(by_t)) == ["b", "c", "a"]

    # A payload the surface doesn't know is answered as faults, the state unchanged.
    {:noreply, refused} = StatusLive.handle_event("mw-event", %{"mw" => "{}"}, by_t)
    assert refused.assigns.state == by_t.assigns.state
    assert {[:instance], :required} in refused.assigns.faults
  end
end
