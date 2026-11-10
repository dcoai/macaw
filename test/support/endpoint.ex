defmodule Macaw.Test.Endpoint do
  @moduledoc false
  # The endpoint Phoenix.LiveViewTest drives a test LiveView through (#293). It is started
  # once, in test_helper.exs, with every setting given to start_link/1: nothing is written
  # to the application environment.
  #
  # An exception to the no-global-state rule (#280), on purpose: the endpoint is a named
  # process whose config Phoenix keeps in :persistent_term, so every async test module
  # shares it. It is read-only after it starts: no test writes to it or depends on another
  # test's use of it, so it is shared infrastructure, like a compiled module, not shared
  # mutable state. What it buys: a click is sent the way LiveView's own client sends it
  # (render_click/2), through a real mount and channel, not by a copy kept in the tests.
  use Phoenix.Endpoint, otp_app: :macaw

  socket("/live", Phoenix.LiveView.Socket)

  @doc false
  # Every setting the tests need, passed to start_link/1.
  def settings do
    [
      secret_key_base: String.duplicate("macaw-test-endpoint-", 4),
      live_view: [signing_salt: "macaw-test-lv"],
      server: false
    ]
  end
end
