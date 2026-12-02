from PIL import Image
p = r'C:/Users/Administrator/.dsh/attachments/v1/objects/f7/f7cdd8da73752ba7871726e32bdb8c2a871325c9d63903206f21a8b47644f26a'
im = Image.open(p).convert('RGB')
crop = im.crop((40, 160, 420, 320)).resize((380*3, 160*3), Image.LANCZOS)
crop.save(r'D:/kaifa/gt_listen/shots/_island_left.png')
print('saved', crop.size)