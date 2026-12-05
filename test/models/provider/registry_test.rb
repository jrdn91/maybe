require "test_helper"

class Provider::RegistryTest < ActiveSupport::TestCase
  test "synth configured with ENV" do
    Setting.stubs(:synth_api_key).returns(nil)

    with_env_overrides SYNTH_API_KEY: "123" do
      assert_instance_of Provider::Synth, Provider::Registry.get_provider(:synth)
    end
  end

  test "synth configured with Setting" do
    Setting.stubs(:synth_api_key).returns("123")

    with_env_overrides SYNTH_API_KEY: nil do
      assert_instance_of Provider::Synth, Provider::Registry.get_provider(:synth)
    end
  end

  test "synth not configured" do
    Setting.stubs(:synth_api_key).returns(nil)

    with_env_overrides SYNTH_API_KEY: nil do
      assert_nil Provider::Registry.get_provider(:synth)
    end
  end

  test "ollama configured with ENV" do
    with_env_overrides OLLAMA_URL: "http://host.docker.internal:11434", OLLAMA_MODEL: "qwen3.5:4b" do
      provider = Provider::Registry.get_provider(:ollama)

      assert_instance_of Provider::Ollama, provider
      assert_equal "qwen3.5:4b", provider.default_model
    end
  end

  test "ollama needs both a URL and a model" do
    with_env_overrides OLLAMA_URL: "http://host.docker.internal:11434", OLLAMA_MODEL: nil do
      assert_nil Provider::Registry.get_provider(:ollama)
    end
  end

  test "preferred LLM provider is Ollama, then OpenAI" do
    Setting.stubs(:openai_access_token).returns(nil)

    with_env_overrides OPENAI_ACCESS_TOKEN: "sk-test", OLLAMA_URL: "http://ollama.test:11434", OLLAMA_MODEL: "qwen3.5:4b" do
      assert_instance_of Provider::Ollama, Provider::Registry.preferred_llm_provider
    end

    with_env_overrides OPENAI_ACCESS_TOKEN: "sk-test", OLLAMA_URL: nil, OLLAMA_MODEL: nil do
      assert_instance_of Provider::Openai, Provider::Registry.preferred_llm_provider
    end

    with_env_overrides OPENAI_ACCESS_TOKEN: nil, OLLAMA_URL: nil, OLLAMA_MODEL: nil do
      assert_nil Provider::Registry.preferred_llm_provider
    end
  end
end
