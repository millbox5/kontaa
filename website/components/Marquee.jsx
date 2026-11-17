import {
  ArrowLeftRight,
  ClipboardCheck,
  FileBarChart,
  Package,
  Smartphone,
  Truck,
  Users,
  WifiOff,
} from "lucide-react";

const ITEMS = [
  { icon: Package, label: "Inventory" },
  { icon: ArrowLeftRight, label: "Receive & issue" },
  { icon: ClipboardCheck, label: "Requisition approvals" },
  { icon: FileBarChart, label: "PDF & Excel reports" },
  { icon: WifiOff, label: "Offline-first" },
  { icon: Truck, label: "Suppliers" },
  { icon: Users, label: "Roles & audit" },
  { icon: Smartphone, label: "MTN MoMo & Airtel Money" },
];

function Row({ hidden = false }) {
  return (
    <div className="flex shrink-0 items-center" aria-hidden={hidden || undefined}>
      {ITEMS.map(({ icon: Icon, label }) => (
        <span key={label} className="marquee__item">
          <Icon size={14} strokeWidth={2} aria-hidden="true" />
          {label}
          <span className="marquee__sep" aria-hidden="true" />
        </span>
      ))}
    </div>
  );
}

export default function Marquee() {
  return (
    <div className="marquee" aria-label="What Kontaa covers">
      <div className="marquee__track">
        <Row />
        <Row hidden />
      </div>
    </div>
  );
}
