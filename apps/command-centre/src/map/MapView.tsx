import { useEffect, useRef, useState } from 'react';
import type { MapData } from '../api';
import { caseId } from '../format';
import { loadGoogleMaps } from './google-maps';

interface Props {
  pins: MapData['pins'];
  selectedId: string | null;
  onSelect: (id: string) => void;
}

/** Live pins for SOS that are active right now. Without a Maps key the list below still works. */
export function MapView({ pins, selectedId, onSelect }: Props) {
  const box = useRef<HTMLDivElement>(null);
  const map = useRef<google.maps.Map | null>(null);
  const markers = useRef(new Map<string, google.maps.Marker>());
  const [status, setStatus] = useState<'loading' | 'ready' | 'unavailable'>('loading');
  const fitted = useRef(false);

  useEffect(() => {
    let cancelled = false;
    loadGoogleMaps()
      .then(() => {
        if (cancelled || !box.current) return;
        map.current = new google.maps.Map(box.current, {
          center: { lat: 28.5355, lng: 77.391 }, // Noida
          zoom: 12,
          streetViewControl: false,
          mapTypeControl: false,
          fullscreenControl: false,
          clickableIcons: false,
        });
        setStatus('ready');
      })
      .catch(() => !cancelled && setStatus('unavailable'));
    return () => {
      cancelled = true;
    };
  }, []);

  useEffect(() => {
    const m = map.current;
    if (status !== 'ready' || !m) return;
    const live = new Set(pins.map((p) => p.id));
    for (const [id, marker] of markers.current) {
      if (!live.has(id)) {
        marker.setMap(null);
        markers.current.delete(id);
      }
    }
    for (const p of pins) {
      const colour = p.stale ? '#98a2b3' : p.isTest ? '#1d4ed8' : '#b42318';
      const icon: google.maps.Symbol = {
        path: google.maps.SymbolPath.CIRCLE,
        scale: p.id === selectedId ? 11 : 8,
        fillColor: colour,
        fillOpacity: 1,
        strokeColor: '#ffffff',
        strokeWeight: 2,
      };
      let marker = markers.current.get(p.id);
      if (!marker) {
        marker = new google.maps.Marker({ map: m, position: p, icon, title: caseId(p.caseNo) });
        marker.addListener('click', () => onSelect(p.id));
        markers.current.set(p.id, marker);
      } else {
        marker.setPosition(p);
        marker.setIcon(icon);
        marker.setTitle(caseId(p.caseNo));
      }
    }
    if (!fitted.current && pins.length > 0) {
      const bounds = new google.maps.LatLngBounds();
      pins.forEach((p) => bounds.extend(p));
      m.fitBounds(bounds, 80);
      if (pins.length === 1) m.setZoom(15);
      fitted.current = true;
    }
  }, [pins, selectedId, status, onSelect]);

  if (status === 'unavailable') {
    return (
      <div className="cc-map cc-map-off" role="status">
        <b>Map is not set up</b>
        <span>
          Add a Google Maps key (VITE_GOOGLE_MAPS_API_KEY) to see pins. The list below shows the
          same cases.
        </span>
      </div>
    );
  }
  return (
    <div className="cc-map">
      <div ref={box} className="cc-map-canvas" aria-label="Live map of active SOS" />
      {status === 'ready' && pins.length === 0 && (
        <div className="cc-map-empty">No active SOS on the map</div>
      )}
    </div>
  );
}
