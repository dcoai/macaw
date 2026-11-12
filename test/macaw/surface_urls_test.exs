defmodule Macaw.SurfaceUrlsTest do
  # A URL in a surface document is the host's to allow (spec/06 §3.1, #244): both readers
  # hold every URL the document holds to the host's `urls:`, closed by default, and give
  # the same answer for the same document.
  use ExUnit.Case, async: true

  alias Macaw.Layers.Url
  alias Macaw.Layers.Url.Policy
  alias Macaw.Surface

  defp url(text) do
    {:ok, url} = Url.new(text)
    url
  end

  defp document do
    {:ok, surface} =
      Surface.new(
        name: "links",
        cells: %{
          "t" => %{
            component: "macaw.table",
            place: %{x: 0, y: 0, w: 12, h: 4},
            settings: %{"home" => url("https://a.example/"), "label" => "Home"},
            slots: %{
              "rows" => %{source: "s", params: %{"from" => url("https://b.example/feed")}}
            }
          }
        }
      )

    surface
  end

  defp both(opts) do
    surface = document()
    {:ok, json} = Surface.to_json(surface)
    {Surface.from_map(Surface.to_map(surface), opts), Surface.from_json(json, opts)}
  end

  @tag verifies: "surface-urls"
  test "closed by default: every URL is refused at its path, the same by both readers" do
    {from_map, from_json} = both([])
    assert from_map == from_json

    assert {:error, faults} = from_map
    paths = Enum.map(faults, &elem(&1, 0))
    assert [:surface, :cells, "t", :settings, "home"] in paths
    assert [:surface, :cells, "t", :slots, "rows", :params, "from"] in paths
    assert Enum.all?(faults, &match?({_path, {:url, _reason}}, &1))

    # The fault never quotes the URL.
    refute inspect(faults) =~ "a.example"

    # from_map/1 is the closed policy.
    assert Surface.from_map(Surface.to_map(document())) == from_map
  end

  @tag verifies: "surface-urls"
  test "a policy that allows the hosts reads the document back, the same by both readers" do
    policy = Policy.new!(schemes: ["https"], hosts: ["a.example", "b.example"])
    {from_map, from_json} = both(urls: policy)

    assert from_map == {:ok, document()}
    assert from_json == from_map

    # One host allowed: the other URL is refused, by both, at its path.
    narrow = Policy.new!(schemes: ["https"], hosts: ["a.example"])
    {from_map, from_json} = both(urls: narrow)
    assert from_map == from_json

    assert {:error, [{[:surface, :cells, "t", :slots, "rows", :params, "from"], {:url, _}}]} =
             from_map
  end

  @tag verifies: "surface-urls"
  test "a urls: that isn't a policy is a fault at [:urls], before anything is read" do
    {from_map, from_json} = both(urls: [schemes: ["https"]])
    assert from_map == {:error, [{[:urls], {:type, :url_policy}}]}
    assert from_json == from_map
  end
end
