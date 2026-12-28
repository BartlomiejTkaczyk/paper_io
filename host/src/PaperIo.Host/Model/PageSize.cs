using System;

namespace PaperIo.Host.Model;

/// <summary>A size in millimetres: a page format or a maximum scan area.</summary>
internal sealed class PageSize
{
    public PageSize(double widthMm, double heightMm)
    {
        WidthMm = widthMm;
        HeightMm = heightMm;
    }

    public double WidthMm { get; }
    public double HeightMm { get; }

    public override string ToString() =>
        FormattableString.Invariant($"{WidthMm:0.##} x {HeightMm:0.##} mm");
}
