import SwiftUI

/// A thermal graph that observes only thermal-state and temperature ingestion.
struct ThermalGraphView: View {
    let history: HistoryQueryProtocol
    let enableStateColoring: Bool
    
    var body: some View {
        // If history is a HistoryIngestor, wrap it in an observing view.
        // Otherwise, render directly (for test mocks that don't need observation).
        if let ingestor = history as? HistoryIngestor {
            ThermalGraphObservedContent(
                history: history,
                updates: ingestor.thermalUpdates,
                enableStateColoring: enableStateColoring
            )
        } else {
            thermalGraphContent
        }
    }
    
    private var thermalGraphContent: some View {
        if ThermalGraphDiagnostics.isEnabled {
            ThermalGraphDiagnostics.shared.beginInvoking(atRevision: -1)
        }
        let series = thermalGraphSeries(
            history: history,
            timeRange: .graphHistory(duration: history.historyDuration)
        )
        let displayedSeries: [GraphSeries]
        if enableStateColoring {
            displayedSeries = series
        } else {
            displayedSeries = series.map {
                GraphSeries(
                    id: $0.id,
                    displayName: $0.displayName,
                    samples: $0.samples,
                    unit: $0.unit,
                    yAxisMin: $0.yAxisMin,
                    yAxisMax: $0.yAxisMax,
                    color: $0.color,
                    colorStrategy: .series,
                    lineStyle: $0.lineStyle,
                    yAxisAllowsExpansion: $0.yAxisAllowsExpansion
                )
            }
        }
        return AnyView(GraphToggleableGraph(
            series: displayedSeries,
            timeRange: .last(history.historyDuration),
            height: 80,
            tileId: "thermal"
        ))
    }
}

/// Observes thermal history without subscribing the dashboard to all ingestion.
private struct ThermalGraphObservedContent: View {
    let history: HistoryQueryProtocol
    @ObservedObject var updates: ThermalHistoryUpdates
    let enableStateColoring: Bool

    var body: some View {
        let _ = updates.revision
        if ThermalGraphDiagnostics.isEnabled {
            ThermalGraphDiagnostics.shared.beginInvoking(atRevision: updates.revision)
        }
        return thermalGraphContent
    }

    private var thermalGraphContent: some View {
        let series = thermalGraphSeries(
            history: history,
            timeRange: .graphHistory(duration: history.historyDuration)
        )
        let displayedSeries: [GraphSeries]
        if enableStateColoring {
            displayedSeries = series
        } else {
            displayedSeries = series.map {
                GraphSeries(
                    id: $0.id,
                    displayName: $0.displayName,
                    samples: $0.samples,
                    unit: $0.unit,
                    yAxisMin: $0.yAxisMin,
                    yAxisMax: $0.yAxisMax,
                    color: $0.color,
                    colorStrategy: .series,
                    lineStyle: $0.lineStyle,
                    yAxisAllowsExpansion: $0.yAxisAllowsExpansion
                )
            }
        }
        return AnyView(GraphToggleableGraph(
            series: displayedSeries,
            timeRange: .last(history.historyDuration),
            height: 80,
            tileId: "thermal"
        ))
    }
}


