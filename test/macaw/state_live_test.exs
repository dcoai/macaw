defmodule Macaw.StateLiveTest do
  # A click on a table's sort button, end to end through a LiveView (spec/03 §1.6), driven
  # by Phoenix.LiveViewTest: the first render with no socket, the connected mount, and a
  # click sent as LiveView's client sends it, through the test endpoint (#293).
  use ExUnit.Case, async: true

  import Phoenix.ConnTest, only: [build_conn: 0]
  import Phoenix.LiveViewTest

  alias Macaw.Test.StatusLive

  @endpoint Macaw.Test.Endpoint

  defp hosts(html),
    do: Regex.scan(~r/<td>([abc])<\/td>/, html, capture: :all_but_first) |> List.flatten()

  @tag verifies: "state-live"
  test "a click on a sort button reaches handle_event as mw-event, and the rows re-order" do
    # Socketless, the first render a visit gets: the initial sort, v ascending, the wire
    # already in the markup, doing nothing until the socket connects.
    {:ok, socketless} = StatusLive.mount(%{}, %{}, %Phoenix.LiveView.Socket{})
    first = socketless.assigns |> StatusLive.render() |> rendered_to_string()
    assert hosts(first) == ["b", "a", "c"]
    assert first =~ ~s(phx-click="mw-event")

    # Connected, through the endpoint: the same order.
    {:ok, view, html} = live_isolated(build_conn(), StatusLive)
    assert hosts(html) == ["b", "a", "c"]

    # A click on the host header's sort button: LiveView sends its phx-click with its
    # phx-value-mw, read by event/3 and applied by apply/2.
    clicked = view |> element(~s(th button[value="host"])) |> render_click()
    assert hosts(clicked) == ["a", "b", "c"]

    assert clicked =~
             ~s(<th scope="col" aria-sort="ascending"><button type="button" phx-click="mw-event")

    by_t = view |> element(~s(th button[value="t"])) |> render_click()
    assert hosts(by_t) == ["b", "c", "a"]

    # A payload the surface doesn't know is answered as faults, the rows unchanged.
    refused = render_click(view, "mw-event", %{"mw" => "{}"})
    assert hosts(refused) == ["b", "c", "a"]
    assert refused =~ "<li>[:instance] :required</li>"
  end
end
