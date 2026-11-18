defmodule Macaw.Template.Kit do
  @moduledoc """
  The template kit (spec/12 §2.1): a template and its registered layers checked against
  the stacked-result rules (spec/06 §2.6), so an author proves in a test that every page
  that may stack them gets a valid page.

      test "the site template and its layers stack" do
        assert Macaw.Template.Kit.check(registry, "site", stacks: [["project_toc", "full_width"]]) == :ok
      end

  It stacks the template alone, the template with each registered layer on it alone, and
  each stack `stacks:` lists, and each of them again with print. A failure is a value,
  never a raise. Adopters add rules as check sets (`Macaw.Template.Kit.Set`), never a kit
  of their own.
  """

  alias Macaw.Layers.{Fault, Names}
  alias Macaw.{Registry, Template}

  @type failure :: %{stack: [String.t()], print: boolean(), faults: [Fault.t(), ...]}

  @doc "`check/3` with no options."
  @spec check(Registry.t(), String.t() | atom()) :: :ok | {:error, [failure(), ...]}
  def check(registry, template), do: check(registry, template, [])

  @doc """
  A template and its layers checked: `:ok`, or `{:error, failures}`, one
  `%{stack: names, print: boolean, faults: faults}` per stack that fails, in stacking
  order (the template alone, each layer on it in name order, then `stacks:`), each
  without print and then with it, its faults `Macaw.Template.stack/3`'s, each naming the
  layer at fault.

    * `stacks:`, a list of lists of layer names, the combinations a site uses;
    * `sets:`, check sets (`Macaw.Template.Kit.Set`), each run on every stack that passes.

  A template the registry doesn't hold is the one failure of the stack `[template]`. An
  option the kit doesn't take is `{[:opts, key], :unknown_key}` and a registry that isn't
  one `{[:registry], {:type, :registry}}`, each a failure of no stack (`stack: []`).
  """
  @spec check(Registry.t(), String.t() | atom(), keyword()) :: :ok | {:error, [failure(), ...]}
  def check(registry, template, opts) do
    case setup(registry, template, opts) do
      {:ok, stacks, sets} ->
        failures =
          for names <- stacks,
              print <- [false, true],
              failure <- run(names, registry, print, sets),
              do: failure

        if failures == [], do: :ok, else: {:error, failures}

      {:error, failures} ->
        {:error, failures}
    end
  end

  defp setup(%Registry{} = registry, template, opts) do
    name = Names.name(template)

    with {:ok, stacks, sets} <- options(opts),
         {:ok, _template} <- known(registry, name) do
      layers = for {layer, %{on: ^name}} <- Registry.layers(registry), do: layer
      stacks = [[name]] ++ for(l <- layers, do: [name, l]) ++ for(s <- stacks, do: [name | s])
      {:ok, Enum.uniq(stacks), sets}
    end
  end

  defp setup(_registry, _template, _opts), do: no_stack([{[:registry], {:type, :registry}}])

  defp options(opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      unknown =
        for {key, _} <- opts, key not in [:stacks, :sets], do: {[:opts, key], :unknown_key}

      stacks = Keyword.get(opts, :stacks, [])
      sets = Keyword.get(opts, :sets, [])

      faults =
        unknown ++
          if(is_list(stacks) and Enum.all?(stacks, &is_list/1),
            do: [],
            else: [{[:opts, :stacks], {:type, :stacks}}]
          ) ++
          if(is_list(sets) and Enum.all?(sets, &set?/1),
            do: [],
            else: [{[:opts, :sets], {:type, :sets}}]
          )

      if faults == [], do: {:ok, stacks, sets}, else: no_stack(faults)
    else
      no_stack([{[:opts], {:type, :keyword}}])
    end
  end

  defp options(_opts), do: no_stack([{[:opts], {:type, :keyword}}])

  defp set?(module),
    do: is_atom(module) and Code.ensure_loaded?(module) and function_exported?(module, :check, 1)

  defp known(registry, name) do
    case Registry.template(registry, name) do
      {:ok, template} ->
        {:ok, template}

      :error ->
        {:error,
         [%{stack: [name], print: false, faults: [{[:names, 0], {:unknown_template, name}}]}]}
    end
  end

  defp no_stack(faults), do: {:error, [%{stack: [], print: false, faults: Fault.sort(faults)}]}

  # One stack, with print or without: its faults, then its check sets' on a pass.
  defp run(names, registry, print, sets) do
    faults =
      case Template.stack(names, registry, print: print) do
        {:ok, stacked} -> Enum.flat_map(sets, & &1.check(stacked))
        {:error, faults} -> faults
      end

    if faults == [],
      do: [],
      else: [%{stack: names, print: print, faults: Fault.sort(faults)}]
  end
end
