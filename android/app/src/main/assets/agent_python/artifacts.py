import json as _agent_json
import math as _agent_math
from itertools import islice as _agent_take


_agent_artifacts = []


def _append_agent_artifact(artifact):
    if len(_agent_artifacts) >= 4:
        raise ValueError("A Python run can show up to four tables or charts.")
    _agent_artifacts.append(artifact)


def show_table(data, title=""):
    """Show up to 40 rows and eight columns of a pandas DataFrame in the chat."""
    data = data.iloc[:40, :8]
    _append_agent_artifact({
        "type": "table",
        "title": str(title)[:100],
        "columns": [str(column)[:150] for column in data.columns],
        "rows": [
            ["" if value is None else str(value)[:150] for value in row]
            for row in data.itertuples(index=False, name=None)
        ],
    })


def show_chart(values, labels=None, title=""):
    """Show a line chart for up to 120 finite numeric values in the chat."""
    points = [float(value) for value in _agent_take(values, 121)]
    if not points or len(points) > 120 or not all(_agent_math.isfinite(value) for value in points):
        raise ValueError("A chart needs between 1 and 120 finite numeric values.")
    _append_agent_artifact({
        "type": "chart",
        "title": str(title)[:100],
        "values": points,
        "labels": [str(label)[:150] for label in _agent_take(labels, len(points))]
        if labels is not None else [],
    })


def _finish_agent_run():
    try:
        return _agent_json.dumps(_agent_artifacts, ensure_ascii=False)
    finally:
        _agent_artifacts.clear()
