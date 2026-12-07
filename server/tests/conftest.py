import pytest

from hausplaner import main as main_mod


@pytest.fixture(autouse=True)
def no_critic(monkeypatch):
    """Der Kritiker-Durchgang (zweiter KI-Aufruf) ist in den Tests aus; test_critic.py schaltet ihn ein."""
    monkeypatch.setattr(main_mod, "CRITIC_ROUNDS", 0)
