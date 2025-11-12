import re
import pandas as pd
import os

# 设置文件路径
file_path = r'C:\Users\wangx\Desktop\fold2.txt'  # 注意使用 raw 字符串避免路径转义问题

# 检查文件是否存在
if not os.path.exists(file_path):
    raise FileNotFoundError(f"文件未找到：{file_path}")

# 读取文件内容
with open(file_path, 'r', encoding='utf-8') as f:
    text = f.read()

# 提取数据的正则表达式
pattern = re.compile(
    r"T=(?P<T>[\d\.]+),\s*sample=(?P<sample>\d+),\s*score=(?P<score>[\d\.]+),"
    r"\s*global_score=(?P<global_score>[\d\.]+),\s*seq_recovery=(?P<seq_recovery>[\d\.]+)"
)

# 提取所有匹配字段
records = [m.groupdict() for m in pattern.finditer(text)]

# 将结果转换为 DataFrame 并设置数据类型
df = pd.DataFrame(records).astype({
    'T': float,
    'sample': int,
    'score': float,
    'global_score': float,
    'seq_recovery': float
})

# 结果保存路径
output_path = r'C:\Users\wangx\Desktop\fold2_parsed_results.xlsx'
df.to_excel(output_path, index=False)

print(f"解析完成，结果已保存为: {output_path}")
