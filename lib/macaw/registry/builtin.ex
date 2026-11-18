defmodule Macaw.Registry.Builtin do
  @moduledoc false
  # The built-in registry, `Macaw.Registry.from_config([])` (spec/12 §1.1), built when macaw
  # is compiled: a constant, so `Macaw.Surface.show/2` given no `registry:` builds nothing
  # per call, and macaw holds no global state for it (spec/00 §4.4 rule 3). Its packages
  # are macaw's own, so nothing a host configures can change it.

  # Building a registry asks whether each package, member and layout is loaded, which
  # doesn't wait for a module the compiler hasn't finished: wait for each first.
  for module <- [Macaw.Builtin | Macaw.Builtin.__members__()] ++ Macaw.Layout.builtins(),
      do: Code.ensure_compiled!(module)

  @registry Macaw.Registry.from_config!([])

  @spec registry() :: Macaw.Registry.t()
  def registry, do: @registry
end
