import threading

import numpy as np
import pytest

from localive.asr import Transcriber, clean
from localive.config import Config


@pytest.mark.parametrize(
    "text",
    [
        "Active les sous-titres.",
        "Que veut dire abonnez-vous en anglais ?",
        "Explique ce qu'est amara.org.",
        "Traduis thanks for watching en français.",
        "Merci d'avoir regardé mon problème, maintenant explique-moi.",
    ],
)
def test_boilerplate_words_do_not_erase_real_requests(text):
    assert clean(text) == text


@pytest.mark.parametrize(
    "text",
    ["Merci d'avoir regardé cette vidéo !", "Abonnez-vous.", "Thanks for watching!", "..."],
)
def test_standalone_boilerplate_and_empty_speech_are_filtered(text):
    assert clean(text) == ""


def test_close_waits_for_native_inference_without_unloading_a_running_model():
    entered = threading.Event()
    release = threading.Event()
    unloaded = threading.Event()

    class SlowSpeech:
        def transcribe(self, **kwargs):
            entered.set()
            assert release.wait(timeout=2)
            assert not unloaded.is_set()
            return {"text": "Bonjour."}

        def __exit__(self, *args):
            unloaded.set()

    transcriber = Transcriber(Config())
    transcriber._speech = SlowSpeech()
    future = transcriber._executor.submit(transcriber._run, np.zeros(512, np.float32))
    try:
        assert entered.wait(timeout=2)
        transcriber.close()
        transcriber.close()  # teardown can be requested twice
        assert not unloaded.is_set()
    finally:
        release.set()
        transcriber.close()
    assert future.result(timeout=2).text == "Bonjour."
    assert unloaded.wait(timeout=2)


def _failing_on(device_failing):
    opened = []

    def fake_open(self, device):
        opened.append(device)
        if device == device_failing:
            raise RuntimeError("unsupported on " + device)

    return opened, fake_open


def test_macos_falls_back_to_cpu_when_apple_gpu_refuses_parakeet(monkeypatch):
    import localive.asr as asr

    opened, fake_open = _failing_on("mps")
    monkeypatch.setattr(asr.sys, "platform", "darwin")
    monkeypatch.setattr(Transcriber, "_open", fake_open)
    config = Config()
    config.asr.device = "mps"
    transcriber = Transcriber(config)
    transcriber._load()
    assert opened == ["mps", "cpu"]
    assert transcriber.label.endswith("(Photon, cpu)")


def test_other_platforms_do_not_hide_a_transcription_failure(monkeypatch):
    import localive.asr as asr

    opened, fake_open = _failing_on("cuda")
    monkeypatch.setattr(asr.sys, "platform", "linux")
    monkeypatch.setattr(Transcriber, "_open", fake_open)
    config = Config()
    config.asr.device = "cuda"
    with pytest.raises(RuntimeError):
        Transcriber(config)._load()
    assert opened == ["cuda"]
