defmodule ChainagentWeb.AgentSkills do
  @moduledoc """
  The site's product guides and its showcase's build skills, read from fixed folders
  when the app compiles: a request looks its path up in a fixed table, and no
  request path reaches the file system. They follow Agent Skills Discovery
  v0.2.0 (https://github.com/cloudflare/agent-skills-discovery-rfc): the index
  lists each skill with its `SKILL.md` description and a zip of its folder with
  that zip's sha256 digest, and each file is also served on its own so the links
  between skills resolve. The zips are built with fixed dates and modes, so the
  same files always give the same digest. Product guides are public in every mode.
  The build guides follow the showcase's admission rules.
  """

  @root Path.expand("../../../skills", __DIR__)
  @plugin_root Path.expand("../../../plugins/chainagent", __DIR__)
  @product_root Path.join(@plugin_root, "skills")
  @products ~w(chainagent-use chainagent-heartbeat chainagent-daily-sweep chainagent-autotake-loop)
  @build ~w(ash-stack ash-backend ash-data ash-frontend ash-security ash-testing ash-webmcp ash-signals elixir-stack animejs onchain-buttons chain-events payments discussions)
  @base "/.well-known/agent-skills"
  @schema "https://schemas.agentskills.io/discovery/0.2.0/schema.json"
  @types %{".md" => "text/markdown", ".py" => "text/x-python", ".yaml" => "application/yaml"}
  @folders Enum.map(@products, &Path.join(@product_root, &1)) ++
             Enum.map(@build, &Path.join(@root, &1))
  @epoch {{1980, 1, 1}, {0, 0, 0}}
  @stat %File.Stat{
    size: 0,
    type: :regular,
    access: :read,
    atime: @epoch,
    mtime: @epoch,
    ctime: @epoch,
    mode: 0o100644,
    links: 1,
    major_device: 0,
    minor_device: 0,
    inode: 0,
    uid: 0,
    gid: 0
  }

  paths = Enum.flat_map(@folders, &Path.wildcard(Path.join(&1, "**")))
  @paths_hash :erlang.phash2(paths)
  files = Enum.filter(paths, &File.regular?/1)
  for file <- files, do: @external_resource(file)

  # A file added to or removed from a served skill rebuilds this module.
  def __mix_recompile__? do
    paths = Enum.flat_map(@folders, &Path.wildcard(Path.join(&1, "**")))
    :erlang.phash2(paths) != @paths_hash
  end

  archive = fn name, entries ->
    files =
      for {path, body} <- entries do
        stat = File.Stat.to_record(%{@stat | size: byte_size(body)})
        {String.to_charlist(path), body, stat}
      end

    {:ok, {_, zip}} = :zip.create(String.to_charlist(name), files, [:memory])
    zip
  end

  skills =
    for folder <- @folders do
      name = Path.basename(folder)
      skill_md = File.read!(Path.join(folder, "SKILL.md"))
      [_, frontmatter] = Regex.run(~r/\A---\n(.*?)\n---\n/s, skill_md)
      [_, ^name] = Regex.run(~r/^name: (.+)$/m, frontmatter)
      [_, description] = Regex.run(~r/^description: (.+)$/m, frontmatter)

      entries =
        for path <- files, String.starts_with?(path, folder <> "/") do
          relative = Path.relative_to(path, folder)
          {relative, Map.fetch!(@types, Path.extname(relative)), File.read!(path)}
        end

      zip =
        archive.(name <> ".zip", Enum.map(entries, fn {path, _type, body} -> {path, body} end))

      %{name: name, description: description, zip: zip, files: entries}
    end

  package_files =
    for name <- ~w(plugin.json mcp.json README.md) do
      path = Path.join(@plugin_root, name)
      @external_resource path
      {name, File.read!(path)}
    end

  plugin_files =
    package_files ++
      for skill <- skills, skill.name in @products, {path, _type, body} <- skill.files do
        {"skills/#{skill.name}/#{path}", body}
      end

  @plugin_name "chainagent-plugin.zip"
  @plugin archive.(@plugin_name, plugin_files)
  @plugin_sources Enum.map(plugin_files, fn {path, body} ->
                    {path, "sha256:" <> Base.encode16(:crypto.hash(:sha256, body), case: :lower)}
                  end)

  indexes =
    for {scope, allowed} <- [product: @products, showcase: @products ++ @build], into: %{} do
      entries =
        for skill <- skills, skill.name in allowed do
          %{
            name: skill.name,
            type: "archive",
            description: skill.description,
            url: "#{@base}/#{skill.name}.zip",
            digest: "sha256:" <> Base.encode16(:crypto.hash(:sha256, skill.zip), case: :lower)
          }
        end

      {scope,
       {"application/json",
        Jason.encode!(%{"$schema" => @schema, "skills" => entries}, pretty: true)}}
    end

  @indexes indexes
  @served Enum.reduce(skills, %{}, fn skill, acc ->
            scope = if skill.name in @products, do: :product, else: :showcase
            zip = Map.put(acc, "#{skill.name}.zip", {scope, {"application/zip", skill.zip}})

            Map.new(skill.files, fn {relative, type, body} ->
              {"#{skill.name}/#{relative}", {scope, {type, body}}}
            end)
            |> Map.merge(zip)
          end)
  @skills for(skill <- skills, skill.name in @build, do: Map.take(skill, [:name, :description]))
  product_guides =
    for skill <- skills, skill.name in @products do
      path = "#{skill.name}/SKILL.md"
      {:product, {_type, source}} = Map.fetch!(@served, path)
      [_, title] = Regex.run(~r/^# (.+)$/m, source)
      %{name: title, description: skill.description, path: "#{@base}/#{path}"}
    end

  @product_guides product_guides

  @doc "The public product guides included in the documentation search and feed."
  def product_guides, do: @product_guides

  @doc "The address every served path hangs from."
  def base, do: @base

  def plugin_path, do: @base <> "/" <> @plugin_name
  def plugin_sources, do: @plugin_sources

  @doc "Build guides linked from the showcase."
  def skills, do: @skills

  @doc "The public index or file, with build guides included only for an admitted showcase visitor."
  def fetch(path, scope \\ :product)
  def fetch("index.json", scope), do: Map.fetch(@indexes, scope)
  def fetch(@plugin_name, _scope), do: {:ok, {"application/zip", @plugin}}

  def fetch(path, scope) do
    case Map.fetch(@served, path) do
      {:ok, {visibility, file}} when visibility == :product or scope == :showcase -> {:ok, file}
      _other -> :error
    end
  end
end
