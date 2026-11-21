defmodule Nimrag.Personal.Credentials do
  @moduledoc """
  Finds the Personal API key and caches the bearer token on disk.

  The key is looked up where Garmin's official Python SDK looks for it, so one setup works for
  both: the `GARMIN_PERSONAL_API_KEY` env var, then the file
  `~/.config/garmin/connect-personal-api-key`.

      {:ok, api_key} = Nimrag.Personal.Credentials.api_key()
      client = Nimrag.Personal.Client.new(api_key: api_key)

  A cached token is restored only for the host and key that created it, see `read_token/2`.
  """

  alias Nimrag.Personal.Client
  alias Nimrag.Personal.Token

  require Logger

  @env_var "GARMIN_PERSONAL_API_KEY"
  @config_path_env "NIMRAG_CONFIG_PATH"

  @doc """
  Finds the API key in the `GARMIN_PERSONAL_API_KEY` env var, then in the file
  `~/.config/garmin/connect-personal-api-key`. Both values are trimmed, and a blank one counts
  as not set.

  Logs a warning, and still uses the key, when the file is readable by group or other.

  Returns `{:error, :not_found}` when neither is set (a missing or blank key file counts as not
  set), and `{:error, {:key_file, path, reason}}` when the key file exists but can't be read, with
  `reason` the `File` error such as `:eacces` or `:eisdir`.

  Options (for tests): `:env` is a map of env vars, `System.get_env/0` by default, and
  `:key_file` is the key file path. Raises `ArgumentError` on any other option.
  """
  @spec api_key(env: %{String.t() => String.t()}, key_file: Path.t()) ::
          {:ok, String.t()}
          | {:error, :not_found}
          | {:error, {:key_file, Path.t(), File.posix()}}
  def api_key(opts \\ []) do
    opts = Keyword.validate!(opts, [:env, :key_file])
    env = Keyword.get_lazy(opts, :env, &System.get_env/0)
    key_file = Keyword.get_lazy(opts, :key_file, &default_key_file/0)

    with :error <- env |> Map.get(@env_var) |> non_blank(),
         :error <- read_key_file(key_file) do
      {:error, :not_found}
    end
  end

  @doc """
  Where `read_token/2` and `write_token/2` keep the token by default:
  `personal_api_token.json` in the `NIMRAG_CONFIG_PATH` directory when that env var is set and
  not blank, else in `~/.config/nimrag`.
  """
  @spec default_token_path() :: Path.t()
  def default_token_path do
    dir =
      case non_blank(System.get_env(@config_path_env)) do
        {:ok, dir} -> Path.expand(dir)
        :error -> Path.expand("~/.config/nimrag")
      end

    Path.join(dir, "personal_api_token.json")
  end

  @doc """
  Reads the token cached by `write_token/2`.

  Errors:

  * a `File` reason such as `:enoent`
  * `:invalid_cache` when the file isn't the expected JSON
  * `:fingerprint_mismatch` when the token was cached for another API key or domain than the
    client's
  """
  @spec read_token(Client.t(), Path.t()) :: {:ok, Token.t()} | {:error, term()}
  def read_token(%Client{} = client, path \\ default_token_path()) do
    with {:ok, content} <- File.read(path),
         {:ok, fingerprint, token} <- decode_cache(content) do
      if fingerprint == Client.fingerprint(client) do
        {:ok, token}
      else
        {:error, :fingerprint_mismatch}
      end
    end
  end

  @doc """
  Caches the client's token, with the fingerprint of the client, in a file only the owner can
  read. Creates the parent directory when needed.

  Returns `{:error, :no_token}` for a client without a token.
  """
  @spec write_token(Client.t(), Path.t()) :: :ok | {:error, term()}
  def write_token(client, path \\ default_token_path())

  def write_token(%Client{token: nil}, _path), do: {:error, :no_token}

  def write_token(%Client{token: %Token{} = token} = client, path) do
    content =
      Jason.encode!(%{
        fingerprint: Client.fingerprint(client),
        access_token: token.access_token,
        expires_at: DateTime.to_iso8601(token.expires_at)
      })

    with :ok <- File.mkdir_p(Path.dirname(path)), do: write_private(path, content)
  end

  # The token is written inside a new directory only the owner can enter, so nobody can open the
  # file before it is 0600. The file is created exclusively, so it never opens an existing file
  # or symlink, and the rename onto `path` (same filesystem) replaces a symlink at `path` instead
  # of writing through it. On any failure the temp directory is removed, and the original error
  # wins over one from the cleanup. Once the rename succeeded the write is done: removing the
  # then empty temp directory is best effort.
  defp write_private(path, content) do
    with {:ok, tmp_dir} <- create_private_dir(path) do
      tmp = Path.join(tmp_dir, "token")

      with :ok <- File.write(tmp, content, [:exclusive]),
           :ok <- File.chmod(tmp, 0o600),
           :ok <- File.rename(tmp, path) do
        File.rmdir(tmp_dir)
        :ok
      else
        {:error, _reason} = error ->
          File.rm(tmp)
          File.rmdir(tmp_dir)
          error
      end
    end
  end

  @doc false
  @spec create_private_dir(Path.t()) :: {:ok, Path.t()} | {:error, File.posix()}
  def create_private_dir(path) do
    dir = "#{path}.#{Base.url_encode64(:crypto.strong_rand_bytes(6))}.tmp"

    with :ok <- File.mkdir(dir) do
      case File.chmod(dir, 0o700) do
        :ok ->
          {:ok, dir}

        {:error, _reason} = error ->
          File.rmdir(dir)
          error
      end
    end
  end

  defp default_key_file, do: Path.expand("~/.config/garmin/connect-personal-api-key")

  defp non_blank(value) when is_binary(value) do
    case String.trim(value) do
      "" -> :error
      trimmed -> {:ok, trimmed}
    end
  end

  defp non_blank(nil), do: :error

  defp read_key_file(path) do
    case File.read(path) do
      {:ok, content} ->
        with {:ok, key} <- non_blank(content) do
          warn_when_shared(path)
          {:ok, key}
        end

      {:error, :enoent} ->
        :error

      {:error, reason} ->
        {:error, {:key_file, path, reason}}
    end
  end

  defp warn_when_shared(path) do
    with {:ok, %File.Stat{mode: mode}} <- File.stat(path),
         true <- Bitwise.band(mode, 0o077) != 0 do
      Logger.warning("#{path} is readable by group or other, run `chmod 600 #{path}`")
    end

    :ok
  end

  defp decode_cache(content) do
    with {:ok, %{"fingerprint" => fingerprint, "access_token" => access_token} = cache}
         when is_binary(fingerprint) and is_binary(access_token) <- Jason.decode(content),
         %{"expires_at" => expires_at} when is_binary(expires_at) <- cache,
         {:ok, expires_at, _offset} <- DateTime.from_iso8601(expires_at) do
      {:ok, fingerprint, %Token{access_token: access_token, expires_at: expires_at}}
    else
      _ -> {:error, :invalid_cache}
    end
  end
end
