@testset "embedding a state in a larger model" begin
    H = [sx*sy*sz, sz*tx*tz]
    source = ODEModel(1.0, 2.0, 1, 1, 3, H; normalize=false)
    target = ODEModel(1.0, 2.0, 1, 2, 3, H; normalize=true)
    E = nested_embedding(source, target)
    @test E' * target.B * E ≈ source.B

    # same velocity field
    x = collect(range(-0.1, 0.1; length=length(source)))
    a, b = VelocityField(source, x), VelocityField(target, E*x)
    @test all(a(c, 0.3, -0.24, 0.7) ≈ b(c, 0.3, -0.24, 0.7) for c in (:u, :v, :w))

    @test_throws ErrorException nested_embedding(target, source)
    @test_throws ArgumentError nested_embedding(source, ODEModel(1.1, 2.0, 1, 1, 3, H))
end
