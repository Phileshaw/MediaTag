import shutil
from pathlib import Path
from mutagen.id3 import ID3, TYER, TDRC, COMM, TPE2, TCON, TIT2, TPE1, TALB

base = Path.home() / "Desktop/MediaTag/Fixtures/base.mp3"
out_dir = Path.home() / "Desktop/MediaTag/Fixtures"

# 1. ID3v2.3 with TYER and English COMM
v23_path = out_dir / "test_v23_tyer.mp3"
shutil.copyfile(base, v23_path)
tags = ID3(v23_path)
tags.add(TIT2(encoding=3, text=["Track v23"]))
tags.add(TPE1(encoding=3, text=["Artist A"]))
tags.add(TALB(encoding=3, text=["Album v23"]))
tags.add(TPE2(encoding=3, text=["Album Artist v23"]))
tags.add(TCON(encoding=3, text=["Rock"]))
tags.add(TYER(encoding=3, text=["1973"]))
tags.add(COMM(encoding=3, lang="eng", desc="", text=["English comment v23"]))
tags.save(v2_version=3)

# 2. ID3v2.4 with TDRC and French-only COMM (fallback test)
v24_fra_path = out_dir / "test_v24_tdrc_fra_only.mp3"
shutil.copyfile(base, v24_fra_path)
tags = ID3(v24_fra_path)
tags.add(TIT2(encoding=3, text=["Track v24 FRA"]))
tags.add(TPE1(encoding=3, text=["Artist B"]))
tags.add(TALB(encoding=3, text=["Album v24"]))
tags.add(TPE2(encoding=3, text=["Album Artist v24"]))
tags.add(TCON(encoding=3, text=["Jazz"]))
tags.add(TDRC(encoding=3, text=["1979-05-12"]))
tags.add(COMM(encoding=3, lang="fra", desc="", text=["Commentaire en français"]))
tags.save(v2_version=4)

# 3. ID3v2.4 with both FRA and ENG COMM (priority test)
v24_multi_path = out_dir / "test_v24_tdrc_fra_and_eng.mp3"
shutil.copyfile(base, v24_multi_path)
tags = ID3(v24_multi_path)
tags.add(TIT2(encoding=3, text=["Track v24 Multi"]))
tags.add(TPE1(encoding=3, text=["Artist C"]))
tags.add(TALB(encoding=3, text=["Album v24"]))
tags.add(TDRC(encoding=3, text=["1984"]))
tags.add(COMM(encoding=3, lang="fra", desc="", text=["Fallback français"]))
tags.add(COMM(encoding=3, lang="eng", desc="", text=["Preferred English"]))
tags.save(v2_version=4)

print("Fixtures created.")
