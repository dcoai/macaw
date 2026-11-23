defmodule Macaw.OverlayDoctestTest do
  # The overlay's and its policy's examples (spec/13 §3.1, §3.2), run as tests.
  use ExUnit.Case, async: true

  doctest Macaw.Overlay
  doctest Macaw.Overlay.Policy
end
