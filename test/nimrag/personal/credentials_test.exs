defmodule Nimrag.Personal.CredentialsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Nimrag.ApiHelper

  alias Nimrag.Personal.Client
  alias Nimrag.Personal.Credentials

  @env_var "GARMIN_PERSONAL_API_KEY"

  @moduletag :tmp_dir

  describe "api_key/1" do
    test "the env var beats the key file", %{tmp_dir: dir} do
      key_file = write_key_file(dir, "file-key\n")

      assert Credentials.api_key(env: %{@env_var => "env-key"}, key_file: key_file) ==
               {:ok, "env-key"}
    end

    test "a blank env var falls back to the key file", %{tmp_dir: dir} do
      key_file = write_key_file(dir, "file-key\n")

      assert Credentials.api_key(env: %{@env_var => "  "}, key_file: key_file) ==
               {:ok, "file-key"}
    end

    test "reads the key file and trims it", %{tmp_dir: dir} do
      key_file = write_key_file(dir, "  \n file-key \n\n")

      assert Credentials.api_key(env: %{}, key_file: key_file) == {:ok, "file-key"}
    end

    test "is not found without the env var and the key file", %{tmp_dir: dir} do
      assert Credentials.api_key(env: %{}, key_file: Path.join(dir, "missing")) ==
               {:error, :not_found}
    end

    test "a blank key file counts as missing", %{tmp_dir: dir} do
      key_file = write_key_file(dir, " \n")

      assert Credentials.api_key(env: %{}, key_file: key_file) == {:error, :not_found}
    end

    test "a key file that can't be read is an error naming the file and the reason",
         %{tmp_dir: dir} do
      assert Credentials.api_key(env: %{}, key_file: dir) == {:error, {:key_file, dir, :eisdir}}
    end

    test "raises on an unknown option", %{tmp_dir: dir} do
      assert_raise ArgumentError, ~r/:nope/, fn ->
        Credentials.api_key(env: %{}, key_file: Path.join(dir, "x"), nope: 1)
      end
    end

    test "trims the env var", %{tmp_dir: dir} do
      env = %{@env_var => " env-key\n"}

      assert Credentials.api_key(env: env, key_file: Path.join(dir, "x")) == {:ok, "env-key"}
    end

    for mode <- [0o644, 0o640, 0o604] do
      test "warns about a key file with mode #{Integer.to_string(mode, 8)}, and still uses it",
           %{tmp_dir: dir} do
        key_file = write_key_file(dir, "file-key\n", unquote(mode))

        log =
          capture_log(fn ->
            assert Credentials.api_key(env: %{}, key_file: key_file) == {:ok, "file-key"}
          end)

        assert log =~ "readable by group or other"
        assert log =~ key_file
      end
    end

    test "does not warn about a private key file", %{tmp_dir: dir} do
      key_file = write_key_file(dir, "file-key\n", 0o600)

      log =
        capture_log(fn ->
          assert Credentials.api_key(env: %{}, key_file: key_file) == {:ok, "file-key"}
        end)

      refute log =~ "readable by group or other"
    end
  end

  describe "write_token/2 and read_token/2" do
    test "round trip gives an equal token and a private file", %{tmp_dir: dir} do
      path = Path.join(dir, "token.json")
      client = client()

      assert Credentials.write_token(client, path) == :ok
      assert Credentials.read_token(client, path) == {:ok, client.token}
      assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o600
    end

    test "creates the parent dir", %{tmp_dir: dir} do
      path = Path.join([dir, "nested", "deeper", "token.json"])

      assert Credentials.write_token(client(), path) == :ok
      assert File.exists?(path)
    end

    test "makes an existing wider file private", %{tmp_dir: dir} do
      path = Path.join(dir, "token.json")
      File.write!(path, "old")
      File.chmod!(path, 0o644)

      assert Credentials.write_token(client(), path) == :ok
      assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o600
    end

    test "writes the fingerprint, the token and an ISO 8601 expiry", %{tmp_dir: dir} do
      path = Path.join(dir, "token.json")
      client = client()

      assert Credentials.write_token(client, path) == :ok

      assert path |> File.read!() |> Jason.decode!() == %{
               "fingerprint" => Client.fingerprint(client),
               "access_token" => client.token.access_token,
               "expires_at" => DateTime.to_iso8601(client.token.expires_at)
             }
    end

    test "replaces a symlink at the path and leaves its target untouched", %{tmp_dir: dir} do
      target = Path.join(dir, "target")
      path = Path.join(dir, "token.json")
      File.write!(target, "keep")
      File.chmod!(target, 0o644)
      File.ln_s!(target, path)

      assert Credentials.write_token(client(), path) == :ok

      assert File.read!(target) == "keep"
      assert Bitwise.band(File.stat!(target).mode, 0o777) == 0o644
      assert {:error, :einval} = File.read_link(path)
      assert {:ok, _token} = Credentials.read_token(client(), path)
    end

    test "a failed rename returns the error and leaves no temp file", %{tmp_dir: dir} do
      path = Path.join(dir, "token.json")
      File.mkdir_p!(path)

      assert {:error, _reason} = Credentials.write_token(client(), path)
      assert File.ls!(dir) == ["token.json"]
      assert File.dir?(path)
    end

    test "create_private_dir/1 makes a directory only the owner can enter", %{tmp_dir: dir} do
      assert {:ok, private} = Credentials.create_private_dir(Path.join(dir, "token.json"))

      assert Bitwise.band(File.stat!(private).mode, 0o777) == 0o700
      assert Path.dirname(private) == dir
    end

    test "leaves no temp file behind", %{tmp_dir: dir} do
      path = Path.join(dir, "token.json")

      assert Credentials.write_token(client(), path) == :ok
      assert File.ls!(dir) == ["token.json"]
    end

    test "write_token without a token is an error and writes nothing", %{tmp_dir: dir} do
      path = Path.join(dir, "token.json")

      assert Credentials.write_token(client(token: nil), path) == {:error, :no_token}
      refute File.exists?(path)
    end

    test "a failed temp directory creation returns the error and leaves nothing behind",
         %{tmp_dir: dir} do
      File.write!(Path.join(dir, "file"), "")

      assert Credentials.write_token(client(), Path.join([dir, "file", "token.json"])) ==
               {:error, :enotdir}

      assert File.ls!(dir) == ["file"]
      assert File.read!(Path.join(dir, "file")) == ""
    end

    test "read_token of another api key or domain is a fingerprint mismatch", %{tmp_dir: dir} do
      path = Path.join(dir, "token.json")
      :ok = Credentials.write_token(client(), path)

      assert Credentials.read_token(client(api_key: "other-key"), path) ==
               {:error, :fingerprint_mismatch}

      assert Credentials.read_token(client(domain: "garmin.cn"), path) ==
               {:error, :fingerprint_mismatch}
    end

    test "read_token of garbage is an invalid cache", %{tmp_dir: dir} do
      path = Path.join(dir, "token.json")
      File.write!(path, "not json")

      assert Credentials.read_token(client(), path) == {:error, :invalid_cache}
    end

    test "read_token of the wrong shape is an invalid cache", %{tmp_dir: dir} do
      path = Path.join(dir, "token.json")
      fingerprint = Client.fingerprint(client())

      valid = %{
        "fingerprint" => fingerprint,
        "access_token" => "t",
        "expires_at" => "2030-01-01T00:00:00Z"
      }

      for json <- [
            ~s([1, 2]),
            Jason.encode!(Map.delete(valid, "access_token")),
            Jason.encode!(Map.delete(valid, "expires_at")),
            Jason.encode!(%{valid | "fingerprint" => 1}),
            Jason.encode!(%{valid | "access_token" => 1}),
            Jason.encode!(%{valid | "expires_at" => 5}),
            Jason.encode!(%{valid | "expires_at" => "tomorrow"})
          ] do
        File.write!(path, json)

        assert Credentials.read_token(client(), path) == {:error, :invalid_cache}, json
      end
    end

    test "read_token of a missing file is :enoent", %{tmp_dir: dir} do
      assert Credentials.read_token(client(), Path.join(dir, "missing.json")) ==
               {:error, :enoent}
    end
  end

  # Reads the real process env, so it can't run next to tests that change it.
  defmodule ProcessEnvTest do
    use ExUnit.Case, async: false

    @env_var "GARMIN_PERSONAL_API_KEY"
    @config_path_var "NIMRAG_CONFIG_PATH"

    test "api_key/0 reads the process env" do
      put_env(@env_var, "process-env-key")

      assert Credentials.api_key() == {:ok, "process-env-key"}
    end

    test "default_token_path/0 lives in the nimrag config dir" do
      put_env(@config_path_var, nil)

      assert Credentials.default_token_path() ==
               Path.expand("~/.config/nimrag/personal_api_token.json")
    end

    test "default_token_path/0 lives in $NIMRAG_CONFIG_PATH when it is set" do
      put_env(@config_path_var, "/tmp/nimrag-config")

      assert Credentials.default_token_path() == "/tmp/nimrag-config/personal_api_token.json"
    end

    test "default_token_path/0 expands a ~ in $NIMRAG_CONFIG_PATH" do
      put_env(@config_path_var, "~/nimrag-cfg")

      assert Credentials.default_token_path() ==
               Path.expand("~/nimrag-cfg/personal_api_token.json")

      refute String.starts_with?(Credentials.default_token_path(), "~")
    end

    test "default_token_path/0 ignores a blank $NIMRAG_CONFIG_PATH" do
      put_env(@config_path_var, " ")

      assert Credentials.default_token_path() ==
               Path.expand("~/.config/nimrag/personal_api_token.json")
    end

    defp put_env(name, value) do
      previous = System.get_env(name)
      if value, do: System.put_env(name, value), else: System.delete_env(name)

      on_exit(fn ->
        if previous, do: System.put_env(name, previous), else: System.delete_env(name)
      end)
    end
  end

  defp write_key_file(dir, content, mode \\ 0o600) do
    path = Path.join(dir, "connect-personal-api-key")
    File.write!(path, content)
    File.chmod!(path, mode)
    path
  end
end
