from PIL import Image
for n in ["dt_00_before_discover","dt_03_home","dt_05_blue_home","dt_06_dark_blue"]:
    im=Image.open(f"shots/{n}.png").convert("RGB")
    im.crop((0,1120,720,1280)).resize((1080,240), Image.LANCZOS).save(f"shots/_dock_{n}.png")
print("ok")