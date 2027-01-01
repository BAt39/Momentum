import os, sys, tempfile, unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
with tempfile.TemporaryDirectory() as work:
    os.environ['MOMENTUM_DATA'] = work + '/data'
    import momentum as m
    import telegram_config as tc
    import telegram_bridge as bridge
    m.init()

    class OptionalVoice(unittest.TestCase):
        def test_optional_runtime(self):
            with tempfile.TemporaryDirectory(dir=work) as sandbox:
                root = Path(sandbox)
                with patch.object(m,'ROOT',root/'app'), patch.object(m,'DATA',root/'data'):
                    (m.ROOT/'python/bin').mkdir(parents=True)
                    (m.ROOT/'python/bin/python3.12').touch()
                    self.assertIsNone(tc.voice_python())
                    voice = root/'voice-venv'
                    (voice/'bin').mkdir(parents=True)
                    (voice/'bin/python').touch()
                    pkg = voice/'lib/python3.12/site-packages/faster_whisper'
                    pkg.mkdir(parents=True)
                    (pkg/'__init__.py').touch()
                    self.assertEqual(tc.voice_python(),voice/'bin/python')
                    with patch.object(tc,'built_in_voice',return_value=True), patch.object(tc,'model_path',return_value=root/'model'), patch.object(m,'safe_data_file',return_value=root/'audio'), patch.object(m,'config',return_value='ru'), patch.object(m,'projects',return_value=[]), patch.object(bridge.subprocess,'run') as run:
                        run.return_value.stdout='test'
                        self.assertEqual(bridge.transcribe({'attachment':'fake'}),'test')
                        self.assertNotIn('PYTHONHOME',run.call_args.kwargs['env'])
    unittest.main()
