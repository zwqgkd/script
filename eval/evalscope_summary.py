#!/usr/bin/env python3
"""
批量汇总 EvalScope benchmark_data.db。

输出单位：
- 请求速率：req/s，对应 --rate
- 并发数：对应 --parallel
- 输出吞吐：token/s
- 请求吞吐：request/s
- 延迟：s
- TTFT / TPOT / ITL：ms
- 成功率：%
- MTP 接受率：%
- 每步输出 Tokens：按 1 / (1 - MTP 接受率) 估算
"""

import argparse
import ast
import csv
import json
import math
import re
import sqlite3
from pathlib import Path
from statistics import mean
from typing import Any, Optional


HEADERS = [
    "请求速率",
    "并发数",
    "总请求",
    "成功",
    "失败",
    "成功率",
    "输出吞吐",
    "请求吞吐",
    "平均延迟",
    "P50延迟",
    "P90延迟",
    "P99延迟",
    "平均TTFT",
    "TTFT P50",
    "TTFT P90",
    "TTFT P99",
    "平均TPOT",
    "TPOT P50",
    "TPOT P90",
    "TPOT P99",
    "平均ITL",
    "ITL P50",
    "ITL P90",
    "ITL P99",
    "平均输入Tokens",
    "平均输出Tokens",
    "每步输出Tokens",
    "MTP接受率",
]


ROUND_DIGITS = {
    "请求速率": 4,
    "并发数": 4,
    "成功率": 2,
    "输出吞吐": 4,
    "请求吞吐": 4,

    "平均延迟": 4,
    "P50延迟": 4,
    "P90延迟": 4,
    "P99延迟": 4,

    "平均TTFT": 2,
    "TTFT P50": 2,
    "TTFT P90": 2,
    "TTFT P99": 2,

    "平均TPOT": 2,
    "TPOT P50": 2,
    "TPOT P90": 2,
    "TPOT P99": 2,

    "平均ITL": 2,
    "ITL P50": 2,
    "ITL P90": 2,
    "ITL P99": 2,

    "平均输入Tokens": 2,
    "平均输出Tokens": 2,
    "每步输出Tokens": 2,
    "MTP接受率": 2,
}


def read_json_file(path: Path) -> Any:
    """读取 JSON 文件，读取失败时返回 None。"""
    try:
        with path.open("r", encoding="utf-8") as file:
            return json.load(file)
    except (OSError, json.JSONDecodeError):
        return None


def normalize_key(key: Any) -> str:
    """把字段名统一成小写下划线格式。"""
    return re.sub(
        r"[^a-z0-9]+",
        "_",
        str(key).lower(),
    ).strip("_")


def scalar_from_value(
    value: Any,
    *,
    minus_one_means_inf: bool = False,
) -> Optional[float]:
    """
    从 JSON 值读取数字。

    支持：
      8
      8.0
      "8"
      [8]
      "inf"
      "infinity"

    minus_one_means_inf=True 时，把 -1 视为无限制。
    """
    if isinstance(value, (list, tuple)):
        if len(value) != 1:
            return None

        value = value[0]

    if isinstance(value, str):
        normalized = value.strip().lower()

        if normalized in {
            "inf",
            "+inf",
            "infinity",
            "+infinity",
            "unlimited",
        }:
            return math.inf

        if normalized in {
            "-inf",
            "-infinity",
        }:
            return -math.inf

    try:
        number = float(value)
    except (TypeError, ValueError):
        return None

    if math.isnan(number):
        return None

    if minus_one_means_inf and number == -1:
        return math.inf

    return number


def find_value_by_keys(
    data: Any,
    keys: set[str],
    *,
    minus_one_means_inf: bool = False,
) -> Optional[float]:
    """
    递归查找 JSON 中匹配字段的第一个标量值。

    会优先检查当前层，再向下递归，避免先命中深层无关字段。
    """
    if isinstance(data, dict):
        for key, value in data.items():
            if normalize_key(key) not in keys:
                continue

            parsed = scalar_from_value(
                value,
                minus_one_means_inf=minus_one_means_inf,
            )

            if parsed is not None:
                return parsed

        for value in data.values():
            parsed = find_value_by_keys(
                value,
                keys,
                minus_one_means_inf=minus_one_means_inf,
            )

            if parsed is not None:
                return parsed

    elif isinstance(data, list):
        for item in data:
            parsed = find_value_by_keys(
                item,
                keys,
                minus_one_means_inf=minus_one_means_inf,
            )

            if parsed is not None:
                return parsed

    return None


def parse_number_from_path(
    db_path: Path,
    labels: tuple[str, ...],
) -> Optional[float]:
    """
    从目录名中解析配置值。

    支持：
      rate_8
      rate_2.5
      rate_inf
      parallel_16
      concurrency_16
    """
    label_pattern = "|".join(
        re.escape(label)
        for label in labels
    )

    pattern = re.compile(
        rf"(?:^|_)(?:{label_pattern})_"
        rf"(inf|infinity|-?(?:\d+(?:\.\d*)?|\.\d+))"
        rf"(?:_|$)",
        flags=re.IGNORECASE,
    )

    for part in reversed(db_path.parts):
        match = pattern.search(part)

        if not match:
            continue

        value = match.group(1).lower()

        if value in {
            "inf",
            "infinity",
        }:
            return math.inf

        return float(value)

    return None


def parse_config_value(
    db_path: Path,
    keys: set[str],
    path_labels: tuple[str, ...],
) -> Optional[float]:
    """
    读取配置值。

    优先级：
    1. benchmark_summary.json
    2. benchmark_args.json
    3. 目录名
    """
    for filename in (
        "benchmark_summary.json",
        "benchmark_args.json",
    ):
        data = read_json_file(
            db_path.parent / filename
        )

        value = find_value_by_keys(
            data,
            keys,
            minus_one_means_inf=True,
        )

        if value is not None:
            return value

    return parse_number_from_path(
        db_path,
        path_labels,
    )


def parse_request_rate(
    db_path: Path,
) -> Optional[float]:
    """读取 EvalScope 的 --rate。"""
    return parse_config_value(
        db_path,
        {
            "rate",
            "request_rate",
            "request_rate_req_s",
            "request_rate_requests_s",
        },
        (
            "rate",
            "request_rate",
        ),
    )


def parse_concurrency(
    db_path: Path,
) -> Optional[float]:
    """读取 EvalScope 的 --parallel。"""
    return parse_config_value(
        db_path,
        {
            "parallel",
            "concurrency",
            "number_of_concurrency",
            "num_concurrency",
        },
        (
            "parallel",
            "concurrency",
        ),
    )


def spec_rate_to_percent(value: Optional[float]) -> Optional[float]:
    """将 0～1 的接受率转换成百分数；保留已按百分数保存的值。"""
    if value is None or not math.isfinite(value):
        return None
    return value * 100 if 0 <= value <= 1 else value


def find_spec_accept_rate(data: Any) -> Optional[float]:
    """从嵌套汇总中查找 Spec. Accept Rate，兼容数字和百分数字符串。"""
    if isinstance(data, dict):
        for key, value in data.items():
            if normalize_key(key) not in {"spec_accept_rate", "spec_acceptance_rate"}:
                continue
            if isinstance(value, str) and value.strip().endswith("%"):
                return to_finite_float(value.strip()[:-1])
            result = spec_rate_to_percent(scalar_from_value(value))
            if result is not None:
                return result
        for value in data.values():
            result = find_spec_accept_rate(value)
            if result is not None:
                return result
    elif isinstance(data, list):
        for value in data:
            result = find_spec_accept_rate(value)
            if result is not None:
                return result
    return None


def parse_spec_accept_rate(db_path: Path) -> Optional[float]:
    """读取 EvalScope 汇总中的 Spec. Accept Rate，返回百分数。"""
    data = read_json_file(db_path.parent / "benchmark_summary.json")
    return find_spec_accept_rate(data)


def display_config_number(
    value: Optional[float],
) -> Any:
    """格式化请求速率或并发数。"""
    if value is None:
        return ""

    if math.isinf(value):
        return "INF" if value > 0 else "-INF"

    if value.is_integer():
        return int(value)

    return value


def table_columns(
    conn: sqlite3.Connection,
    table: str,
) -> set[str]:
    """读取 SQLite 表字段。"""
    return {
        row[1]
        for row in conn.execute(
            f"PRAGMA table_info({table})"
        ).fetchall()
    }


def first_existing(
    columns: set[str],
    *names: str,
) -> Optional[str]:
    """从候选字段中返回数据库实际存在的第一个字段。"""
    for name in names:
        if name in columns:
            return name

    return None


def unique_not_none(
    values: list[Optional[str]],
) -> list[str]:
    """移除 None 和重复字段，同时保持原始顺序。"""
    result: list[str] = []

    for value in values:
        if value is not None and value not in result:
            result.append(value)

    return result


def to_finite_float(
    value: Any,
) -> Optional[float]:
    """安全转换成有限浮点数。"""
    if value is None:
        return None

    try:
        result = float(value)
    except (TypeError, ValueError):
        return None

    if not math.isfinite(result):
        return None

    return result


def is_success_value(
    value: Any,
) -> bool:
    """兼容 SQLite 中不同形式的布尔值。"""
    if isinstance(value, str):
        return value.strip().lower() in {
            "1",
            "true",
            "yes",
        }

    return bool(value)


def safe_mean(
    values: list[float],
) -> float:
    """无数据时返回 NaN。"""
    return mean(values) if values else math.nan


def evalscope_percentile(
    values: list[float],
    percentile: int,
) -> float:
    """
    按 EvalScope 当前方式计算百分位：

        index = int(n * percentile / 100)
    """
    if not values:
        return math.nan

    sorted_values = sorted(values)

    if percentile >= 100:
        return sorted_values[-1]

    index = int(
        len(sorted_values)
        * percentile
        / 100
    )

    index = min(
        index,
        len(sorted_values) - 1,
    )

    return sorted_values[index]


def parse_itl_values(
    value: Any,
) -> list[float]:
    """
    解析 inter_token_latencies。

    EvalScope 通常将其保存为 JSON 数组字符串：

        [0.012, 0.014, 0.013]

    返回值单位为秒。
    """
    if value is None:
        return []

    if isinstance(value, bytes):
        try:
            value = value.decode("utf-8")
        except UnicodeDecodeError:
            return []

    decoded: Any = value

    if isinstance(value, str):
        text = value.strip()

        if not text:
            return []

        try:
            decoded = json.loads(text)
        except json.JSONDecodeError:
            try:
                decoded = ast.literal_eval(text)
            except (ValueError, SyntaxError):
                parsed = to_finite_float(text)

                return (
                    [parsed]
                    if parsed is not None
                    else []
                )

    if isinstance(decoded, (list, tuple)):
        result: list[float] = []

        for item in decoded:
            parsed = to_finite_float(item)

            if parsed is not None:
                result.append(parsed)

        return result

    parsed = to_finite_float(decoded)

    return (
        [parsed]
        if parsed is not None
        else []
    )


def summarize_database(
    db_path: Path,
) -> dict[str, Any]:
    """汇总单个 EvalScope benchmark_data.db。"""

    with sqlite3.connect(db_path) as conn:
        tables = {
            row[0]
            for row in conn.execute(
                """
                SELECT name
                FROM sqlite_master
                WHERE type='table'
                """
            ).fetchall()
        }

        if "result" not in tables:
            raise RuntimeError(
                "不存在 result 表，"
                f"当前表：{sorted(tables)}"
            )

        columns = table_columns(
            conn,
            "result",
        )

        success_col = first_existing(
            columns,
            "success",
        )

        start_col = first_existing(
            columns,
            "start_time",
        )

        completed_col = first_existing(
            columns,
            "completed_time",
            "end_time",
        )

        latency_col = first_existing(
            columns,
            "latency",
            "query_latency",
        )

        ttft_col = first_existing(
            columns,
            "first_chunk_latency",
            "ttft",
        )

        tpot_col = first_existing(
            columns,
            "time_per_output_token",
            "tpot",
        )

        itl_col = first_existing(
            columns,
            "inter_token_latencies",
            "inter_chunk_latency",
            "inter_token_latency",
            "itl",
        )

        input_col = first_existing(
            columns,
            "prompt_tokens",
            "input_tokens",
        )

        output_col = first_existing(
            columns,
            "completion_tokens",
            "output_tokens",
        )

        spec_accept_rate_col = first_existing(
            columns,
            "spec_accept_rate",
            "spec_acceptance_rate",
        )

        spec_correct_drafts_col = first_existing(
            columns,
            "spec_num_correct_drafts",
        )

        spec_proposed_drafts_col = first_existing(
            columns,
            "spec_num_proposed_drafts",
        )

        stream_col = first_existing(
            columns,
            "is_stream",
        )

        if success_col is None:
            raise RuntimeError(
                "result 表中找不到 success 字段，"
                f"当前字段：{sorted(columns)}"
            )

        selected_columns = unique_not_none([
            success_col,
            start_col,
            completed_col,
            latency_col,
            ttft_col,
            tpot_col,
            itl_col,
            input_col,
            output_col,
            spec_accept_rate_col,
            spec_correct_drafts_col,
            spec_proposed_drafts_col,
            stream_col,
        ])

        query = (
            "SELECT "
            + ", ".join(selected_columns)
            + " FROM result"
        )

        rows = conn.execute(query).fetchall()

    column_index = {
        name: index
        for index, name
        in enumerate(selected_columns)
    }

    def get(
        row: tuple[Any, ...],
        column: Optional[str],
    ) -> Any:
        if column is None:
            return None

        return row[column_index[column]]

    total_requests = len(rows)
    successful_requests = 0

    # Wall time 覆盖所有请求，包括失败请求。
    starts: list[float] = []
    completions: list[float] = []

    latencies_s: list[float] = []

    all_ttfts_s: list[float] = []
    stream_ttfts_s: list[float] = []

    all_tpots_s: list[float] = []
    stream_tpots_s: list[float] = []

    itls_s: list[float] = []

    input_tokens: list[float] = []
    output_tokens: list[float] = []
    spec_accept_rates: list[float] = []
    spec_correct_drafts = 0.0
    spec_proposed_drafts = 0.0

    has_stream_success = False

    for row in rows:
        start = to_finite_float(
            get(row, start_col)
        )

        completed = to_finite_float(
            get(row, completed_col)
        )

        if start is not None:
            starts.append(start)

        if completed is not None:
            completions.append(completed)

        if not is_success_value(
            get(row, success_col)
        ):
            continue

        successful_requests += 1

        latency = to_finite_float(
            get(row, latency_col)
        )

        ttft = to_finite_float(
            get(row, ttft_col)
        )

        tpot = to_finite_float(
            get(row, tpot_col)
        )

        prompt_tokens = to_finite_float(
            get(row, input_col)
        )

        completion_tokens = to_finite_float(
            get(row, output_col)
        )

        if latency is not None:
            latencies_s.append(latency)

        if ttft is not None:
            all_ttfts_s.append(ttft)

        if tpot is not None:
            all_tpots_s.append(tpot)

        if prompt_tokens is not None:
            input_tokens.append(prompt_tokens)

        if completion_tokens is not None:
            output_tokens.append(
                completion_tokens
            )

        spec_accept_rate = to_finite_float(
            get(row, spec_accept_rate_col)
        )
        if spec_accept_rate is not None:
            spec_accept_rates.append(spec_accept_rate)

        correct_drafts = to_finite_float(
            get(row, spec_correct_drafts_col)
        )
        proposed_drafts = to_finite_float(
            get(row, spec_proposed_drafts_col)
        )
        if (
            correct_drafts is not None
            and proposed_drafts is not None
            and proposed_drafts > 0
        ):
            spec_correct_drafts += correct_drafts
            spec_proposed_drafts += proposed_drafts

        itls_s.extend(
            parse_itl_values(
                get(row, itl_col)
            )
        )

        is_stream = (
            is_success_value(
                get(row, stream_col)
            )
            if stream_col is not None
            else False
        )

        if is_stream:
            has_stream_success = True

            if ttft is not None:
                stream_ttfts_s.append(ttft)

            if tpot is not None:
                stream_tpots_s.append(tpot)

    failed_requests = (
        total_requests - successful_requests
    )

    duration_s = (
        max(completions) - min(starts)
        if starts and completions
        else math.nan
    )

    if (
        math.isfinite(duration_s)
        and duration_s > 0
    ):
        request_throughput = (
            successful_requests / duration_s
        )

        output_throughput = (
            sum(output_tokens) / duration_s
        )

    else:
        request_throughput = math.nan
        output_throughput = math.nan

    success_rate = (
        successful_requests
        / total_requests
        * 100
        if total_requests
        else 0.0
    )

    # 流式测试时，TTFT/TPOT 仅统计流式成功请求。
    # 纯非流式测试时，回退到全部成功请求。
    if has_stream_success:
        ttfts_s = stream_ttfts_s
        tpots_s = stream_tpots_s
    else:
        ttfts_s = all_ttfts_s
        tpots_s = all_tpots_s

    # Latency 保持秒。
    # TTFT、TPOT、ITL 转换为毫秒。
    ttfts_ms = [
        value * 1000
        for value in ttfts_s
    ]

    tpots_ms = [
        value * 1000
        for value in tpots_s
    ]

    itls_ms = [
        value * 1000
        for value in itls_s
    ]

    mtp_accept_rate = parse_spec_accept_rate(db_path)
    if mtp_accept_rate is None and spec_proposed_drafts > 0:
        mtp_accept_rate = spec_correct_drafts / spec_proposed_drafts * 100
    if mtp_accept_rate is None and spec_accept_rates:
        mtp_accept_rate = spec_rate_to_percent(mean(spec_accept_rates))

    # Spec. Accept Rate = 1 - 1 / Decoded Tok/Iter。
    # 100% 时分母为零；无效或缺失的接受率均在 CSV 中留空。
    tokens_per_step = (
        1 / (1 - mtp_accept_rate / 100)
        if mtp_accept_rate is not None and 0 <= mtp_accept_rate < 100
        else None
    )

    return {
        "请求速率": display_config_number(
            parse_request_rate(db_path)
        ),

        "并发数": display_config_number(
            parse_concurrency(db_path)
        ),

        "总请求": total_requests,
        "成功": successful_requests,
        "失败": failed_requests,
        "成功率": success_rate,

        "输出吞吐": output_throughput,
        "请求吞吐": request_throughput,

        "平均延迟": safe_mean(
            latencies_s
        ),

        "P50延迟": evalscope_percentile(
            latencies_s,
            50,
        ),

        "P90延迟": evalscope_percentile(
            latencies_s,
            90,
        ),

        "P99延迟": evalscope_percentile(
            latencies_s,
            99,
        ),

        "平均TTFT": safe_mean(
            ttfts_ms
        ),

        "TTFT P50": evalscope_percentile(
            ttfts_ms,
            50,
        ),

        "TTFT P90": evalscope_percentile(
            ttfts_ms,
            90,
        ),

        "TTFT P99": evalscope_percentile(
            ttfts_ms,
            99,
        ),

        "平均TPOT": safe_mean(
            tpots_ms
        ),

        "TPOT P50": evalscope_percentile(
            tpots_ms,
            50,
        ),

        "TPOT P90": evalscope_percentile(
            tpots_ms,
            90,
        ),

        "TPOT P99": evalscope_percentile(
            tpots_ms,
            99,
        ),

        "平均ITL": safe_mean(
            itls_ms
        ),

        "ITL P50": evalscope_percentile(
            itls_ms,
            50,
        ),

        "ITL P90": evalscope_percentile(
            itls_ms,
            90,
        ),

        "ITL P99": evalscope_percentile(
            itls_ms,
            99,
        ),

        "平均输入Tokens": safe_mean(
            input_tokens
        ),

        "平均输出Tokens": safe_mean(
            output_tokens
        ),
        "每步输出Tokens": tokens_per_step,
        "MTP接受率": mtp_accept_rate,
    }


def format_value(
    header: str,
    value: Any,
) -> Any:
    """按照指标类型保留小数位。"""
    if isinstance(value, float):
        if not math.isfinite(value):
            return ""

        return round(
            value,
            ROUND_DIGITS.get(header, 4),
        )

    return value


def sortable_config_value(
    value: Any,
) -> tuple[int, float]:
    """将请求速率或并发数转换成排序键。"""
    if value == "":
        return 2, math.inf

    if value == "INF":
        return 1, math.inf

    try:
        return 0, float(value)
    except (TypeError, ValueError):
        return 2, math.inf


def summary_sort_key(
    row: dict[str, Any],
) -> tuple[int, float, int, float]:
    """先按请求速率排序，再按并发数排序。"""
    rate_group, rate_value = (
        sortable_config_value(
            row["请求速率"]
        )
    )

    concurrency_group, concurrency_value = (
        sortable_config_value(
            row["并发数"]
        )
    )

    return (
        rate_group,
        rate_value,
        concurrency_group,
        concurrency_value,
    )


def main() -> None:
    parser = argparse.ArgumentParser(
        description=(
            "批量汇总 EvalScope "
            "benchmark_data.db"
        )
    )

    parser.add_argument(
        "root_dir",
        nargs="?",
        default="./outputs",
        help=(
            "EvalScope 输出根目录，"
            "默认 ./outputs"
        ),
    )

    parser.add_argument(
        "-o",
        "--output",
        default="evalscope_summary.csv",
        help=(
            "输出 CSV 文件，"
            "默认 evalscope_summary.csv"
        ),
    )

    args = parser.parse_args()

    root_dir = Path(args.root_dir)

    if not root_dir.exists():
        raise SystemExit(
            f"目录不存在：{root_dir}"
        )

    db_files = sorted(
        root_dir.rglob(
            "benchmark_data.db"
        )
    )

    if not db_files:
        raise SystemExit(
            f"在 {root_dir} 下没有找到 "
            "benchmark_data.db"
        )

    summaries: list[dict[str, Any]] = []

    for db_path in db_files:
        try:
            summary = summarize_database(
                db_path
            )

            summaries.append(summary)

            print(
                "[OK] "
                f"请求速率={summary['请求速率']} "
                f"并发数={summary['并发数']} "
                f"总请求={summary['总请求']} "
                f"{db_path}"
            )

        except Exception as exc:
            print(
                f"[SKIP] {db_path}: {exc}"
            )

    if not summaries:
        raise SystemExit(
            "没有成功解析任何测试结果"
        )

    summaries.sort(
        key=summary_sort_key
    )

    output_path = Path(args.output)

    output_path.parent.mkdir(
        parents=True,
        exist_ok=True,
    )

    with output_path.open(
        "w",
        encoding="utf-8-sig",
        newline="",
    ) as file:
        writer = csv.DictWriter(
            file,
            fieldnames=HEADERS,
        )

        writer.writeheader()

        for row in summaries:
            writer.writerow({
                header: format_value(
                    header,
                    row.get(header),
                )
                for header in HEADERS
            })

    print()
    print(
        f"共汇总 {len(summaries)} 组结果"
    )

    print(
        f"结果文件：{output_path.resolve()}"
    )

    print(
        "单位："
        "请求速率=req/s；"
        "并发数=--parallel；"
        "输出吞吐=tok/s；"
        "请求吞吐=req/s；"
        "延迟=s；"
        "TTFT/TPOT/ITL=ms；"
        "成功率=%"
    )


if __name__ == "__main__":
    main()

