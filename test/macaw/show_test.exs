defmodule Macaw.ShowTest do
  # The registry a host's configuration names (spec/12 §1.1) and the one-call render
  # (spec/06 §3.7). Nothing here reads or writes the application environment.
  use ExUnit.Case, async: true

  alias Macaw.{Registry, Surface}
  alias Macaw.Test.Rows

  # A component that shows the mode its context was given.
  defmodule Mode do
    use Macaw.Component, name: "test.mode", kinds: [:content]

    @impl true
    def render(:content, assigns), do: {:safe, "<p>#{assigns.context.mode}</p>"}
  end

  defmodule ModePackage do
    def __members__, do: [Mode]
  end

  @now ~U[2026-11-01 00:00:00Z]
  @sources %{"lat" => {%Rows{rows: [%{"t" => @now, "v" => 1.0, "host" => "a"}]}, nil}}

  @tag verifies: "registry-from-config"
  test "a configuration's registry is its packages and layouts, Builtin always first" do
    {:ok, registry} = Registry.from_config(packages: [Macaw.Test.Package])
    assert Registry.packages(registry) == [Macaw.Builtin, Macaw.Test.Package]
    assert {:ok, Macaw.Builtin.Table} = Registry.component(registry, "macaw.table")
    assert {:ok, Macaw.Test.Note} = Registry.component(registry, "test.note")
    assert Registry.packages(Registry.from_config!([])) == [Macaw.Builtin]

    # A bad configuration is a value, and its `!` twin raises exactly there.
    assert Registry.from_config(packages: [String], layouts: "x") ==
             {:error, [{[String], :not_a_package}, {[:layouts], {:not_a_list, "x"}}]}

    assert_raise ArgumentError, ~r/the registry can't be built/, fn ->
      Registry.from_config!(packages: [String])
    end

    # The same configuration, the same registry, and another configuration its own.
    assert Registry.from_config!(packages: [Macaw.Test.Package]) == registry

    assert {:ok, Mode} =
             Registry.component(Registry.from_config!(packages: [ModePackage]), "test.mode")

    assert Registry.component(Registry.from_config!(packages: [ModePackage]), "test.note") ==
             :error

    # The registry API names no default read from the application environment.
    refute function_exported?(Registry, :default, 0)
    refute function_exported?(Registry, :default!, 0)
  end

  @tag verifies: "surface-show"
  test "show/2 renders what validate/3 then render/2 render, given the same now, and answers validation's faults" do
    attrs = [name: "ops", cells: [%{component: "macaw.table", source: "lat"}]]
    builtin = Registry.from_config!([])

    {:ok, s} = Surface.new(attrs)
    {:ok, v} = Surface.validate(s, builtin, @sources)
    expected = Surface.render(v, sources: @sources, now: @now, ceiling: 1_000)

    env = [sources: @sources, now: @now, ceiling: 1_000]
    assert Surface.show(s, env) == {:ok, expected}
    assert Surface.show({:ok, s}, env) == {:ok, expected}
    assert Surface.show(attrs, env) == {:ok, expected}
    assert Surface.show(s, [{:registry, builtin} | env]) == {:ok, expected}

    # With no registry: the built-in one, so another package's component needs the host's.
    {:ok, noted} = Surface.new(name: "ops", cells: [%{name: "n", component: "test.note"}])
    host = Registry.from_config!(packages: [Macaw.Test.Package])
    assert Surface.show(noted, env) == Surface.validate(noted, builtin, @sources)
    assert {:error, [_ | _]} = Surface.show(noted, env)
    assert {:ok, {:safe, _html}} = Surface.show(noted, [{:registry, host} | env])

    # Validation's faults, and new/1's, as they are.
    {:ok, bad} = Surface.new(name: "ops", cells: [%{name: "x", component: "nobody.here"}])
    assert Surface.show(bad, env) == Surface.validate(bad, builtin, @sources)
    assert Surface.show([name: "ops", cells: []], env) == {:error, [{[:cells], :empty}]}

    # The ceiling is the host's to give: required, and never read from configuration.
    assert Surface.show(s, sources: @sources, now: @now) == {:error, [{[:ceiling], :required}]}

    assert Surface.show(s, sources: @sources, now: @now, ceiling: :nope) ==
             {:error, [{[:ceiling], {:type, :pos_integer}}]}

    # Every fault of the env at once, by key.
    assert Surface.show(s, now: @now, registry: :nope) ==
             {:error,
              [
                {[:ceiling], :required},
                {[:registry], {:type, :registry}},
                {[:sources], :required}
              ]}

    assert Surface.show(s, sources: [], ceiling: 1) == {:error, [{[:sources], {:type, :map}}]}

    # A surface that isn't one answers its own faults, as new/1 does.
    assert Surface.show(nil, env) == {:error, [{[], {:type, :map}}]}

    # With no now, the call reads the clock once itself.
    assert {:ok, {:safe, _html}} = Surface.show(s, sources: @sources, ceiling: 1_000)
  end

  @tag verifies: "surface-show-registry"
  test "show/2 given no registry validates against the built-in one and builds no registry" do
    attrs = [name: "ops", cells: [%{component: "macaw.table", source: "lat"}]]
    {:ok, s} = Surface.new(attrs)
    env = [sources: @sources, now: @now, ceiling: 1_000]
    builtin = Registry.from_config!([])

    {shown, built} = Macaw.Test.Calls.count({Registry, :new, :_}, fn -> Surface.show(s, env) end)

    assert shown == Surface.show(s, [{:registry, builtin} | env])
    assert {:ok, {:safe, _html}} = shown
    assert built == 0, "show/2 built #{built} registries"

    # The constant is the registry from_config([]) builds now.
    assert Macaw.Registry.Builtin.registry() == builtin

    # The built-in one, so another package's component is unknown to it.
    {:ok, noted} = Surface.new(name: "ops", cells: [%{name: "n", component: "test.note"}])
    assert Surface.show(noted, env) == Surface.validate(noted, builtin, @sources)
  end

  @tag verifies: "surface-show"
  test "show/2's mode is socketless unless given, and follows a LiveView socket's connection" do
    registry = Registry.new!([ModePackage])
    {:ok, s} = Surface.new(name: "ops", cells: [%{component: "test.mode"}])
    env = [sources: %{}, now: @now, ceiling: 100, registry: registry]

    html = fn extra ->
      {:ok, safe} = Surface.show(s, env ++ extra)
      Phoenix.HTML.safe_to_string(safe)
    end

    assert html.([]) =~ "<p>socketless</p>"
    assert html.(mode: :neutral) =~ "<p>neutral</p>"
    assert html.(socket: %{transport_pid: self()}) =~ "<p>live</p>"
    assert html.(socket: %{transport_pid: nil}) =~ "<p>socketless</p>"
  end
end
